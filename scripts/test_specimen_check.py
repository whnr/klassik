"""Checks that the arguments of specimen_check.py select pages and shards, and that shards cover every page."""

import importlib.util
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location(
    "specimen_check", Path(__file__).resolve().parents[1] / "design/scripts/specimen_check.py"
)
specimen_check = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(specimen_check)


class SelectPagesTests(unittest.TestCase):
    def test_no_argument_selects_every_page(self):
        self.assertEqual(specimen_check.select_pages([]), specimen_check.PAGES)

    def test_a_name_selects_the_page_and_its_variants(self):
        selected = specimen_check.select_pages(["library.html"])
        self.assertEqual(
            selected,
            tuple(page for page in specimen_check.PAGES if page.split("?")[0] == "library.html"),
        )
        self.assertIn("library.html?edit=1", selected)

    def test_names_keep_the_order_of_pages(self):
        selected = specimen_check.select_pages(["search.html", "library.html"])
        self.assertEqual(
            selected,
            tuple(page for page in specimen_check.PAGES if page.split("?")[0] in {"library.html", "search.html"}),
        )

    def test_an_unknown_name_is_an_error(self):
        with self.assertRaises(SystemExit) as raised:
            specimen_check.select_pages(["nope.html"])
        self.assertIn("nope.html", str(raised.exception))


class ShardTests(unittest.TestCase):
    def test_shards_cover_every_page_and_mode_once(self):
        full = [(page, mode) for page in specimen_check.PAGES for mode in specimen_check.MODES]
        shards = [run for index in (1, 2, 3) for run in specimen_check.shard_runs(specimen_check.PAGES, index, 3)]
        self.assertCountEqual(shards, full)

    def test_no_shard_argument_runs_everything(self):
        self.assertEqual(specimen_check.parse_shard(["work.html"]), (1, 1, ["work.html"]))

    def test_a_shard_argument_keeps_the_page_names(self):
        self.assertEqual(specimen_check.parse_shard(["--shard", "2/3", "work.html"]), (2, 3, ["work.html"]))

    def test_a_wrong_shard_is_an_error(self):
        for value in (["--shard"], ["--shard", "0/3"], ["--shard", "4/3"], ["--shard", "two"]):
            with self.subTest(value=value), self.assertRaises(SystemExit):
                specimen_check.parse_shard(value)


if __name__ == "__main__":
    unittest.main()
