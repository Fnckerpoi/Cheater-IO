from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch
import unittest
import os
from publish_build import publish


class PublishTests(unittest.TestCase):
    def test_interruption_at_each_alias(self):
        names = ["TurboAssistant-Swift.h", "TurboIOPrivateAddon.dylib", "libTurboAssistant.dylib"]
        for existing in (0, 1, len(names)):
            for stop in range(len(names)):
                with self.subTest(existing=existing, stop=stop), TemporaryDirectory() as root:
                    output = Path(root)
                    for name in names[:existing]:
                        (output / name).write_text("old")
                    for version in ("first", "retry"):
                        (output / version).mkdir()
                        for name in names:
                            (output / version / name).write_text(version)
                    replace = os.replace
                    def interrupt(src, dst):
                        if dst.name == names[stop]:
                            raise OSError("interrupted")
                        replace(src, dst)
                    with patch("publish_build.os.replace", side_effect=interrupt), self.assertRaises(OSError):
                        publish(output / "first", output, "standard")
                    for name in names:
                        public = output / name
                        self.assertFalse(public.is_symlink() and not public.exists())
                    visible = {(output / name).read_text() for name in names if (output / name).exists()}
                    self.assertLessEqual(len(visible), 1)
                    publish(output / "retry", output, "standard")
                    self.assertEqual({(output / name).read_text() for name in names}, {"retry"})

    def test_interrupted_migration_and_rebuild(self):
        for variant in ("standard", "ota586"):
            names = ["TurboAssistant-Swift.h", "TurboIOPrivateAddon.dylib"]
            if variant == "standard":
                names.append("libTurboAssistant.dylib")
            with self.subTest(variant=variant), TemporaryDirectory() as root:
                output = Path(root)
                def stage(version):
                    work = output / version
                    work.mkdir()
                    for name in names:
                        (work / name).write_text(version)
                    return work
                for name in names:
                    (output / name).write_text("old")
                for n, expected in enumerate(("old", "0")):
                    with patch("publish_build.exchange", side_effect=OSError), self.assertRaises(OSError):
                        publish(stage("err" + str(n)), output, variant)
                    self.assertEqual({(output / f).read_text() for f in names}, {expected})
                    publish(stage(str(n)), output, variant)
                    self.assertEqual({(output / f).read_text() for f in names}, {str(n)})


if __name__ == "__main__":
    unittest.main()
