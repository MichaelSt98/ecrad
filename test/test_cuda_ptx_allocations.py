from pathlib import Path
import tempfile
import unittest

from audit_cuda_ptx_allocations import audit, parse_ptx


class PtxAllocationTest(unittest.TestCase):
    def test_external_declaration_not_mistaken_for_body(self):
        rows = parse_ptx(".extern .func (.param .b64 r) malloc(.param .b64 size);\n"
                         ".visible .entry kernel() { ret; }", "test.ptx")
        self.assertEqual([r["name"] for r in rows], ["kernel"])

    def test_transitive_heap_call_and_fixed_local_storage(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "test.ptx"
            path.write_text(".visible .func helper() { call.uni (r), malloc, (n); ret; }\n"
                            ".visible .entry kernel() .maxntid 128,1,1 {\n"
                            ".local .align 16 .b8 __local_depot0[48];\n"
                            "call.uni helper, (); ret; }")
            rows = audit([path])["functions"]
        kernel = next(r for r in rows if r["kind"] == "entry")
        self.assertEqual(kernel["potential_reachable_heap_calls"], ["malloc"])
        self.assertEqual(kernel["ptx_local_depot_bytes"], 48)


if __name__ == "__main__":
    unittest.main()
