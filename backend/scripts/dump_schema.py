"""Génère la migration SQL PostgreSQL à partir des modèles SQLAlchemy.

Usage : python -m scripts.dump_schema > migrations/0001_initial.sql
"""
from sqlalchemy.dialects import postgresql
from sqlalchemy.schema import CreateIndex, CreateTable

from app.db import Base
from app import models  # noqa: F401  (enregistre les tables)

dialect = postgresql.dialect()
print("-- EchoGuinée : schéma initial PostgreSQL (généré depuis app/models.py)")
print("BEGIN;")
for table in Base.metadata.sorted_tables:
    print(str(CreateTable(table).compile(dialect=dialect)).strip() + ";\n")
    for idx in table.indexes:
        print(str(CreateIndex(idx).compile(dialect=dialect)).strip() + ";")
print("COMMIT;")
