import importlib.util
import shutil
import unittest
from pathlib import Path


SCRIPT = Path(__file__).parents[2] / "scripts" / "lib" / "prepare_logic_wrapper.py"
SPEC = importlib.util.spec_from_file_location("prepare_logic_wrapper", SCRIPT)
MODULE = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(MODULE)


STUB = """\
module facial_v2 (
  output tri0 cambuf_int2_in,
  input resetn
);
assign unused = resetn;
endmodule
"""

BODY = """\
assign mem_ahb_hreadyout = 1'b1;
MAIN main(
  .cambuf_int2_in(cambuf_int2_in),
  .capture_status_in(capture_status_in),
);
"""

class PrepareLogicWrapperTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(__file__).parent / ".prepare_logic_wrapper_tmp"
        if self.root.exists():
            shutil.rmtree(self.root)
        self.root.mkdir()

    def tearDown(self):
        if self.root.exists():
            shutil.rmtree(self.root)

    def test_stub_installs_body_and_is_idempotent(self):
        wrapper = self.root / "facial_v2.v"
        body = self.root / "facial_v2_body.vh"
        wrapper.write_text(STUB, encoding="utf-8")
        body.write_text(BODY, encoding="utf-8")

        self.assertTrue(MODULE.patch_wrapper(wrapper, body))
        first = wrapper.read_bytes()
        text = first.decode("utf-8")
        self.assertIn("MAIN main(", text)
        self.assertIn(".capture_status_in(capture_status_in),", text)
        self.assertNotIn("assign unused = resetn;", text)

        self.assertFalse(MODULE.patch_wrapper(wrapper, body))
        self.assertEqual(first, wrapper.read_bytes())

    def test_existing_project_wrapper_is_idempotent(self):
        wrapper = self.root / "facial_v2.v"
        body = self.root / "facial_v2_body.vh"
        wrapper.write_text(
            STUB.replace(
                "output tri0 cambuf_int2_in,",
                "output tri0 cambuf_int2_in,\n"
                "  output tri0        capture_status_in,",
            ).replace(
                "assign unused = resetn;",
                "assign mem_ahb_hreadyout = 1'b1;\n"
                "MAIN main(\n"
                "  .cambuf_int2_in(cambuf_int2_in),\n"
                "  .capture_status_in(capture_status_in),\n"
                ");"
                "",
            ),
            encoding="utf-8",
        )
        body.write_text(BODY, encoding="utf-8")
        before = wrapper.read_bytes()
        self.assertFalse(MODULE.patch_wrapper(wrapper, body))
        self.assertEqual(before, wrapper.read_bytes())

    def test_header_is_refreshed_from_generated_template(self):
        wrapper = self.root / "facial_v2.v"
        template = self.root / "facial_v2_tmpl.v"
        body = self.root / "facial_v2_body.vh"
        wrapper.write_text(STUB, encoding="utf-8")
        template.write_text(
            STUB.replace(
                "output tri0 cambuf_int2_in,",
                "output tri0 cambuf_int2_in,\n  input tri0 capture_status_in,",
            ),
            encoding="utf-8",
        )
        body.write_text(BODY, encoding="utf-8")
        self.assertTrue(MODULE.patch_wrapper(wrapper, body))
        text = wrapper.read_text(encoding="utf-8")
        self.assertIn("input tri0 capture_status_in,", text)
        self.assertIn("MAIN main(", text)
        self.assertFalse(MODULE.patch_wrapper(wrapper, body))

    def test_stale_main_body_is_replaced(self):
        wrapper = self.root / "facial_v2.v"
        body = self.root / "facial_v2_body.vh"
        wrapper.write_text(
            STUB.replace(
                "assign unused = resetn;",
                "assign stale_body = resetn;\n"
                "MAIN main(\n"
                "  .cambuf_int2_in(cambuf_int2_in),\n"
                ");",
            ),
            encoding="utf-8",
        )
        body.write_text(BODY, encoding="utf-8")
        self.assertTrue(MODULE.patch_wrapper(wrapper, body))
        text = wrapper.read_text(encoding="utf-8")
        self.assertNotIn("assign stale_body = resetn;", text)
        self.assertIn("assign mem_ahb_hreadyout = 1'b1;", text)
        self.assertFalse(MODULE.patch_wrapper(wrapper, body))

    def test_missing_anchors_fail(self):
        body = self.root / "facial_v2_body.vh"
        body.write_text(BODY, encoding="utf-8")
        no_port = self.root / "no_port.v"
        no_port.write_text(
            "module facial_v2(input resetn);\nendmodule\n",
            encoding="utf-8",
        )
        with self.assertRaises(SystemExit):
            MODULE.patch_wrapper(no_port, body)

        no_main_body = self.root / "no_main.vh"
        no_main_body.write_text("assign something = 1'b0;\n", encoding="utf-8")
        no_main = self.root / "no_main.v"
        no_main.write_text(STUB, encoding="utf-8")
        with self.assertRaises(SystemExit):
            MODULE.patch_wrapper(no_main, no_main_body)

        existing_main = self.root / "existing_main.v"
        existing_main.write_text(
            STUB.replace(
                "assign unused = resetn;",
                "MAIN main(\n"
                "  .cambuf_int2_in(cambuf_int2_in),\n"
                ");",
            ),
            encoding="utf-8",
        )
        with self.assertRaises(SystemExit):
            MODULE.patch_wrapper(existing_main, self.root / "missing.vh")


if __name__ == "__main__":
    unittest.main()
