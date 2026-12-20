import sys
import unittest
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import catalog


class CatalogTests(unittest.TestCase):
    def test_incremental(self):
        before = catalog.read_recipes()
        after = dict(before)
        after["k8s", "v1.99.0"] = ["registry.k8s.io/kube-apiserver:v1.99.0"]
        self.assertEqual(catalog.select(after, before, "all", "all"),
                         [{"component": "k8s", "version": "v1.99.0"}])
        self.assertEqual(catalog.select(before, after, "all", "all"), [])
        self.assertEqual(catalog.select(before, before, "all", "all"), [])

    def test_manual(self):
        recipes = catalog.read_recipes()
        self.assertEqual(catalog.select(recipes, {}, "registry", "3.1.1"),
                         [{"component": "registry", "version": "3.1.1"}])
        self.assertEqual(catalog.select(recipes, {}, "containerd", "unknown"), [])

    def test_flat_names(self):
        for sources in catalog.read_recipes().values():
            for source in sources:
                target = catalog.target_image(source, "ghcr.io/kubeclipper")
                self.assertEqual(target.count("/"), 2)
                self.assertNotIn("/kubectl:", target)


if __name__ == "__main__":
    unittest.main()
