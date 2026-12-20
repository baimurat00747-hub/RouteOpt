

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


@unittest.skipUnless(shutil.which("docker"), "Docker CLI unavailable")
class ComposeTests(unittest.TestCase):
    def setUp(self):
        root = Path(__file__).resolve().parents[2]
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name)

        names = (
            "docker-compose.yml",
            "compose.local.yml",
            "compose.server.yml",
            ".env.example",
            ".env.server.example",
        )
        for name in names:
            shutil.copy2(root / name, self.directory / name)
        self.environment = {
            key: value
            for key, value in os.environ.items()
            if not key.startswith(("COMPOSE_", "ROUTEOPT_", "POSTGRES_"))
            and key not in {"DATABASE_URL", "GRAPH_PATH"}
        }

    def compose(self, variant, *options):
        env_file = ".env.example" if variant == "local" else ".env.server.example"
        result = subprocess.run(
            [
                "docker", "compose", "--env-file", env_file,
                "-f", "docker-compose.yml", "-f", f"compose.{variant}.yml",
                *options, "config", "--format", "json",
            ],
            cwd=self.directory,
            env=self.environment,
            capture_output=True,
            text=True,
            check=True,
        )
        return json.loads(result.stdout)

    def test_local_entry_point_and_private_network(self):
        config = self.compose("local")
        services = config["services"]
        self.assertEqual(set(services), {"gateway", "backend", "db", "ollama"})
        self.assertTrue(config["networks"]["backend"]["internal"])
        self.assertEqual(set(services["gateway"]["networks"]), {"edge"})
        self.assertEqual(set(services["backend"]["networks"]), {"edge", "backend"})
        self.assertEqual(set(services["db"]["networks"]), {"backend", "db-local"})
        self.assertEqual(set(services["ollama"]["networks"]), {"backend", "ollama-downloads"})
        self.assertNotIn("ports", services["ollama"])
        db_port, = services["db"]["ports"]
        self.assertEqual(
            (db_port["host_ip"], db_port["published"], db_port["target"]),
            ("127.0.0.1", "5433", 5432),
        )
        self.assertNotIn("ports", services["backend"])
        port, = services["gateway"]["ports"]
        self.assertEqual((port["host_ip"], port["published"], port["target"]), ("127.0.0.1", "8080", 80))
        self.assertIn("@db:5432/", services["backend"]["environment"]["DATABASE_URL"])
        self.assertIsNone(services["backend"]["environment"].get("GRAPH_PATH"))
        for upstream, downstream in (("db", "backend"), ("backend", "gateway")):
            self.assertEqual(
                services[downstream]["depends_on"][upstream]["condition"], "service_healthy"
            )
        mount = next(volume for volume in services["backend"]["volumes"] if volume["target"] == "/app/data")
        self.assertTrue(mount["read_only"])
        self.assertEqual(mount["target"], "/app/data")

    def test_baseline_stays_optional_and_internal(self):
        service = self.compose("local", "--profile", "baseline")["services"]["routing-engine"]
        self.assertNotIn("ports", service)
        self.assertEqual(set(service["networks"]), {"backend"})

    def test_server_uses_release_images_and_exposes_tls_only(self):
        self.environment.update(
            ROUTEOPT_GATEWAY_IMAGE="routeopt/gateway:test",
            ROUTEOPT_BACKEND_IMAGE="routeopt/backend:test",
            ROUTEOPT_DB_IMAGE="routeopt/db:test",
            ROUTEOPT_TLS_DIR="./tls",
            POSTGRES_PASSWORD="test-fixture-password",
        )
        services = self.compose("server")["services"]
        for name in ("backend", "db"):
            self.assertEqual(services[name]["image"], f"routeopt/{name}:test")
            self.assertNotIn("build", services[name])
            self.assertNotIn("ports", services[name])
        port, = services["gateway"]["ports"]
        self.assertEqual((port["published"], port["target"]), ("443", 443))
        mounts = {volume["target"]: volume for volume in services["gateway"]["volumes"]}
        self.assertTrue(mounts["/etc/nginx/tls"]["read_only"])
        self.assertTrue(mounts["/etc/nginx/conf.d/default.conf"]["source"].endswith("/server.conf"))


if __name__ == "__main__":
    unittest.main()
