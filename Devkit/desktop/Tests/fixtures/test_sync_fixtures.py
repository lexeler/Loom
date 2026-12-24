import pathlib
import runpy
import tempfile
import unittest


tool = runpy.run_path(str(pathlib.Path(__file__).resolve().parents[2] / "sync-fixtures.py"))
closure = tool["closure"]


class SyncFixturesTests(unittest.TestCase):
    def test_nested_screens_keep_their_own_mocks(self):
        files = {
            "left/item.loom": 'Text("Left")',
            "left/item.mock.json": '{"scenarios":{"left":{}}}',
            "right/item.loom": 'Text("Right")',
            "right/item.mock.json": '{"scenarios":{"right":{}}}',
        }
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            for name, source in files.items():
                file = root / "screens" / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(source, encoding="utf-8")
            screens = {"left/item": "screens", "right/item": "screens"}
            self.assertEqual(closure(root, screens), files)

    def test_nested_relative_imports_keep_their_paths(self):
        files = {
            "sample.loom": 'import "./summary.loom"\nimport "./left/item.loom"\nimport "./right/item.loom"',
            "summary.loom": 'Text("Summary")',
            "left/item.loom": 'import "./detail/label.loom"\nimport "../shared.loom"',
            "left/detail/label.loom": 'import "../../common/./label.loom"\nimport "../shared files/a+b.loom"\nText("Left")',
            "left/shared files/a+b.loom": 'Text("Extra")',
            "right/item.loom": 'import "./../shared.loom"\nText("Right")',
            "shared.loom": 'import "./common/label.loom"',
            "common/label.loom": 'Text("Label")',
            "sample.mock.json": "{}",
        }
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            for name, source in files.items():
                file = root / "screens" / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(source, encoding="utf-8")
            self.assertEqual(closure(root, {"sample": "screens"}), files)

    def test_indented_and_tab_separated_imports_keep_their_modules(self):
        files = {
            "sample.loom": '  import "./label.loom"\n\timport\tparts from "./parts.loom"\nText(label + parts.suffix)',
            "label.loom": 'let label = "Hello"',
            "parts.loom": '\timport\t"./nested/suffix.loom"\nlet suffix = nestedSuffix',
            "nested/suffix.loom": 'let nestedSuffix = "!"',
        }
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            for name, source in files.items():
                file = root / "screens" / name
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_text(source, encoding="utf-8")
            self.assertEqual(closure(root, {"sample": "screens"}), files)

    def test_imports_cannot_leave_the_screen_directory(self) -> None:
        source = 'import "../outside/item.loom"\nimport "./outside/.."'
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            screens = root / "screens"
            screens.mkdir()
            outside = root / "outside"
            outside.mkdir()
            (outside / "item.loom").write_text('Text("Outside")', encoding="utf-8")
            (screens / "sample.loom").write_text(source, encoding="utf-8")
            self.assertEqual(
                closure(root, {"sample": "screens"}), {"sample.loom": source}
            )

    def test_imports_follow_the_source_file_but_keep_the_exported_path(self) -> None:
        source = 'import "./left/item.loom"\nimport "./external.loom"'
        item = 'import "../shared.loom"'
        with tempfile.TemporaryDirectory() as folder:
            root = pathlib.Path(folder)
            screens = root / "screens"
            real = screens / "real" / "sub"
            real.mkdir(parents=True)
            (screens / "left").mkdir()
            (real / "item.loom").write_text(item, encoding="utf-8")
            (real.parent / "shared.loom").write_text('Text("Real")', encoding="utf-8")
            (screens / "shared.loom").write_text('Text("Other")', encoding="utf-8")
            (root / "outside.loom").write_text('Text("Outside")', encoding="utf-8")
            try:
                (screens / "left/item.loom").symlink_to(real / "item.loom")
                (screens / "external.loom").symlink_to(root / "outside.loom")
            except (NotImplementedError, PermissionError) as error:
                self.skipTest(str(error))
            except OSError as error:
                if getattr(error, "winerror", None) != 1314:
                    raise
                self.skipTest(str(error))
            (screens / "sample.loom").write_text(source, encoding="utf-8")
            self.assertEqual(
                closure(root, {"sample": "screens"}),
                {
                    "sample.loom": source,
                    "left/item.loom": item,
                    "shared.loom": 'Text("Real")',
                },
            )
            (screens / "alias.loom").symlink_to(real / "item.loom")
            screen = screens / "sample.loom"
            screen.write_text('import "./alias.loom"', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "shared.loom"):
                closure(root, {"sample": "screens"})
            screen.write_text(source + '\nimport "./shared.loom"', encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "shared.loom"):
                closure(root, {"sample": "screens"})

    def test_icon_lists_are_found_in_the_app_and_in_the_package(self):
        entries = '= [\n        ("icon.%s", .%s),\n    ]\n'
        lists = [entries % name for name in (("direct", "tabContacts"), ("upright", "settingsSecurity"), ("asset", "iconQuote"))]
        old = "private let loomBaseDirectIcons {}private let loomBaseUprightIcons {}private let loomBaseAssets {}private var bundledIconsTheme".format(*lists)
        shared = "private static let directIcons {}private static let uprightIcons {}private static let assets {}".format(*lists)
        app = 'private let loomAppImageSpecs = [("icon.wallet", "Wallet")]\n    let files: [("icon.paper", "Paper")]'
        for files in ({tool["INSTALL"]: old}, {tool["INSTALL"]: app, tool["IMAGES"]: shared}):
            with tempfile.TemporaryDirectory() as folder:
                root = pathlib.Path(folder)
                for name, source in files.items():
                    (root / name).parent.mkdir(parents=True, exist_ok=True)
                    (root / name).write_text(source, encoding="utf-8")
                source, upright = tool["icon_tables"](root)
                self.assertEqual([name in source for name in ("icon.direct", "icon.upright", "icon.asset", "icon.wallet", "icon.paper")], [True, True, True, tool["IMAGES"] in files, False])
                self.assertEqual([name in upright for name in ("icon.direct", "icon.upright", "icon.asset")], [False, True, False])
