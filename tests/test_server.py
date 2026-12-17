import json
import os
import threading
import unittest
from http.server import ThreadingHTTPServer
from unittest import mock
from urllib.error import HTTPError
from urllib.request import urlopen

from app.server import Handler

ENV = {"APP_VERSION": "1.2.3", "APP_ENV": "prod", "GIT_SHA": "abc1234", "IGNORED": "<x>"}


class ServerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.srv = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        cls.base = f"http://127.0.0.1:{cls.srv.server_port}"

    @classmethod
    def tearDownClass(cls) -> None:
        cls.srv.shutdown()
        cls.srv.server_close()

    def get(self, path: str) -> tuple[int, str]:
        with urlopen(self.base + path) as r:
            return r.status, r.read().decode()

    @mock.patch.dict(os.environ, ENV)
    def test_version_endpoint_reports_the_deployed_build(self) -> None:
        status, body = self.get("/version")
        self.assertEqual(status, 200)
        info = json.loads(body)
        self.assertEqual(info.pop("started_at")[:2], "20")
        self.assertEqual(info, {"version": "1.2.3", "environment": "prod", "git_sha": "abc1234"})

    @mock.patch.dict(os.environ, {**ENV, "APP_VERSION": "<script>"})
    def test_page_shows_version_escaped(self) -> None:
        _, body = self.get("/")
        self.assertIn("&lt;script&gt;", body)
        self.assertNotIn("<script>", body)
        self.assertIn("abc1234", body)

    def test_defaults_when_not_deployed(self) -> None:
        with mock.patch.dict(os.environ, clear=True):
            _, body = self.get("/version")
        self.assertEqual(json.loads(body)["version"], "local")

    def test_health_and_404(self) -> None:
        self.assertEqual(self.get("/healthz"), (200, "ok"))
        with self.assertRaises(HTTPError) as e:
            self.get("/nope")
        self.assertEqual(e.exception.code, 404)


if __name__ == "__main__":
    unittest.main()
