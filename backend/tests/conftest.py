import os
import tempfile
from pathlib import Path

_tmp = Path(tempfile.mkdtemp(prefix="echoguinee_test_"))
os.environ["ECHO_ENV"] = "test"
os.environ["ECHO_DATABASE_URL"] = f"sqlite:///{(_tmp / 'test.db').as_posix()}"
os.environ["ECHO_STORAGE_DIR"] = str(_tmp / "media")
os.environ["ECHO_BOOTSTRAP_ADMIN_PASSWORD"] = "admin-test-password"

import pytest  # noqa: E402
from fastapi.testclient import TestClient  # noqa: E402

from app.main import app  # noqa: E402
from app.seed import run as seed  # noqa: E402


@pytest.fixture(scope="session")
def client():
    seed()
    with TestClient(app) as c:
        yield c


def auth(token: str) -> dict:
    return {"Authorization": f"Bearer {token}"}
