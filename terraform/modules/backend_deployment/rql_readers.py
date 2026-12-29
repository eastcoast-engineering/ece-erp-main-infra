"""Provision dedicated readers on existing PostgreSQL targets. No schema or record writes."""
from contextlib import ExitStack
from hashlib import sha256
import os
from pathlib import Path
import re
import sys
from urllib.parse import unquote, urlsplit

import psycopg
from psycopg import sql


OWNERS = {"MAIN": "employments", "AI": "employee_agents", "ADMIN": "admin_accounts",
          "LEAD": "directory_leads", "DOMAIN": "registrar_policies"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def permissions():
    data = Path(os.environ["RQL_READER_MANIFEST"]).read_bytes()
    require(sha256(data).hexdigest() == os.environ["RQL_MANIFEST_SHA256"], "Unreviewed manifest")
    allowed = {owner: {} for owner in OWNERS}
    for line in data.decode("utf8").splitlines():
        owner, table, columns = line.split("\t")
        require(owner in {"MAIN", "AI"}, "Unregistered owner")
        names = columns.split(",")
        require(all(re.fullmatch("[a-z_][a-z0-9_]*", v) for v in [table, *names]), "Bad identifier")
        require(table not in allowed[owner], "Duplicate table")
        allowed[owner][table] = set(names)
    require(set(allowed["AI"]) == {"employee_agents", "ai_model_connections", "ai_token_usage"}, "Unexpected AI tables")
    require("employments" in allowed["MAIN"], "Missing employment permissions")
    return allowed


def provision():
    allowed = permissions()
    environment = os.environ["RQL_ENVIRONMENT"]
    require(environment in ("local", "dev", "prod"), "Unsupported environment")
    seen = set()
    with ExitStack() as stack:
        for owner, marker in OWNERS.items():
            print("Checking", owner, flush=True)
            name = "workwife_rql_" + owner.lower()
            role = sql.Identifier(name)
            admin_url = os.environ[f"RQL_{owner}_OWNER_URL"]
            reader_url = os.environ[f"RQL_{owner}_DATABASE_URL"]
            admin, reader = map(urlsplit, (admin_url, reader_url))
            require(admin.scheme in ("postgres", "postgresql") and reader.scheme in ("postgres", "postgresql"),
                    "Expected PostgreSQL")
            require((admin.hostname, admin.port, admin.path) == (reader.hostname, reader.port, reader.path)
                    and reader.username == name and len(reader.password or "") >= 32, "Mismatched target or role")
            require(all(not u.query and not u.fragment and u.hostname and u.path.strip("/") for u in (admin, reader)),
                    "Use single-host URLs and libpq environment for TLS")
            local = admin.hostname in ("127.0.0.1", "localhost", "::1")
            require(local == (environment == "local"), "Invalid environment target")
            options = {"connect_timeout": 5, "sslmode": "disable" if local else "verify-full"}
            conn = stack.enter_context(psycopg.connect(admin_url, **options))
            db = conn.execute("SELECT inet_server_addr(),inet_server_port(),current_database()").fetchone()
            require(db not in seen and conn.execute("SELECT to_regclass(%s)", ("public."+marker,)).fetchone()[0],
                    "Duplicate or wrong database")
            seen.add(db)
            exists = conn.execute("SELECT 1 FROM pg_roles WHERE rolname=%s", (name,)).fetchone()
            if exists:
                # Never change a password, adopt a privileged role or revoke existing access.
                check = stack.enter_context(psycopg.connect(reader_url, **options))
                require(check.execute("SELECT current_user", ()).fetchone()[0] == name, "Wrong reader")
            else:
                password = unquote(reader.password).encode()
                verifier = conn.pgconn.encrypt_password(password, name.encode(), b"scram-sha-256").decode()
                conn.execute(sql.SQL("CREATE ROLE {} LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE "
                                     "NOINHERIT NOREPLICATION NOBYPASSRLS CONNECTION LIMIT 8 PASSWORD {}")
                             .format(role, sql.Literal(verifier)))
                conn.execute(sql.SQL("ALTER ROLE {} SET default_transaction_read_only=on").format(role))
                conn.execute(sql.SQL("ALTER ROLE {} SET search_path=pg_catalog,public").format(role))
            require(conn.execute("""
                SELECT NOT (rolsuper OR rolcreatedb OR rolcreaterole OR rolreplication OR rolbypassrls OR rolinherit)
                  AND 'default_transaction_read_only=on'=ANY(rolconfig)
                  AND NOT EXISTS (SELECT FROM pg_auth_members WHERE member=r.oid)
                FROM pg_roles r WHERE rolname=%s
            """, (name,)).fetchone()[0], "Unsafe reader")
            conn.execute(sql.SQL("GRANT CONNECT ON DATABASE {} TO {}").format(sql.Identifier(db[2]), role))
            conn.execute(sql.SQL("GRANT USAGE ON SCHEMA public TO {}").format(role))
            for table, columns in allowed[owner].items():
                conn.execute(sql.SQL("GRANT SELECT ({}) ON public.{} TO {}").format(
                    sql.SQL(",").join(map(sql.Identifier, sorted(columns))), sql.Identifier(table), role))
            rows = conn.execute("""
                SELECT c.relname,a.attname,has_column_privilege(%s,c.oid,a.attnum,'SELECT'),
                       has_column_privilege(%s,c.oid,a.attnum,'INSERT,UPDATE')
                       OR has_table_privilege(%s,c.oid,'DELETE,TRUNCATE')
                FROM pg_class c JOIN pg_attribute a ON c.oid=a.attrelid
                WHERE c.relnamespace='public'::regnamespace AND c.relkind IN ('r','p','v','m','f')
                  AND a.attnum>0 AND NOT a.attisdropped
            """, (name, name, name))
            for table, column, can_read, can_write in rows:
                require(not can_write and can_read == (column in allowed[owner].get(table, set())),
                        "Unexpected column access")
            print(owner, len(allowed[owner]), "approved relations", flush=True)


if __name__ == "__main__":
    try:
        provision()
    except Exception as error:
        # libpq exceptions can contain connection information. Do not log them.
        print("Reader setup failed", type(error).__name__, getattr(error, "sqlstate", None), file=sys.stderr)
        sys.exit(1)
