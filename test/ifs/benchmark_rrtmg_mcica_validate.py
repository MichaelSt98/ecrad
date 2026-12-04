"""Same-sampler baseline/candidate GPU checks; never relax tolerances.

Runs every configured case with both GPU builds in separate processes and
requires finite, exactly equal saved outputs. Cases that cannot execute, for
example GPU longwave aerosol scattering on this branch, are recorded as
errors and are never counted as passes.

Configuration is by environment variables:

  ECRAD_INPUT                  Original benchmark input NetCDF file (required)
  ECRAD_GPU_BASELINE_BUILD     GPU build without the register cap (required)
  ECRAD_GPU_CANDIDATE_BUILD    GPU build with the opt-in register cap (required)
  ECRAD_VALIDATION_COLUMNS     Columns per case (default 97: partial NPROMA32
                               blocks and partial resident tiles)
  ECRAD_VALIDATION_OFFSET      Start column of the changed-input slice (137)
  ECRAD_VALIDATION_OUT         Output directory
                               (default: ./controlled-validation-<id>)
"""
import json
import os
from pathlib import Path
import re
import subprocess

import benchmark_rrtmg_mcica_node as bench

repo = Path(__file__).resolve().parents[2]
columns = int(os.environ.get("ECRAD_VALIDATION_COLUMNS", 97))
offset = int(os.environ.get("ECRAD_VALIDATION_OFFSET", 137))
baseline_build = Path(os.environ["ECRAD_GPU_BASELINE_BUILD"])
candidate_build = Path(os.environ["ECRAD_GPU_CANDIDATE_BUILD"])
root = Path(os.environ.get("ECRAD_VALIDATION_OUT",
    f"controlled-validation-{os.environ.get('SLURM_JOB_ID', 'manual')}"))
root.mkdir(parents=True, exist_ok=False)

# Materialize global per-column seeds before deriving the two case inputs, so
# both binaries always see identical seed values.
full = root / "full.nc"
bench.clone(Path(os.environ["ECRAD_INPUT"]), full, 0, columns, add_seeds=True)
changed = root / "changed.nc"
bench.clone(Path(os.environ["ECRAD_INPUT"]), changed, offset, offset + columns,
            add_seeds=True)

variants = {
    "rrtmg": {},
    "rrtmg-delta": {"do_sw_delta_scaling_with_gases": "true"},
    "rrtmg-noaer": {"use_aerosols": "false"},
    "rrtmg-lwscat": {"do_lw_aerosol_scattering": "true"},
    "ecckd": {"gas_model_name": '"ECCKD"', "use_general_cloud_optics": "true",
              "do_cloud_aerosol_per_sw_g_point": "true",
              "do_cloud_aerosol_per_lw_g_point": "true"},
}
report = {"cases": {}, "errors": {}, "fingerprints": {}}
for precision in ("sp", "dp"):
    for label, settings in variants.items():
        for driver, block, resident in (
                ("ecrad", 32, False), ("ecrad_ifs", 32, False),
                ("ecrad_ifs_blocked", 15, False),
                ("ecrad_ifs_blocked", 32, True)):
            key = f"{precision}-{label}-{driver}-{block}-resident{int(resident)}"
            config = root / f"{key}.nam"
            bench.configure(repo / "test/ifs/benchmark_gpu.nam", config, block, 3)
            text = config.read_text()
            for name, value in settings.items():
                text, count = re.subn(rf"(?mi)^(\s*{name}\s*=\s*)[^,\n]+",
                                     rf"\g<1>{value}", text)
                assert count == 1, name
            config.write_text(text)
            env = dict(os.environ, OMP_NUM_THREADS="1", ACC_DEVICE_NUM="0",
                       ACC_DEVICE_TYPE="nvidia")
            for name in ("ECRAD_FULL_BATCH_SIZE", "ECRAD_ACC_RESIDENT_FIELDS"):
                env.pop(name, None)
            if resident:
                env.update(ECRAD_FULL_BATCH_SIZE="2", ECRAD_ACC_RESIDENT_FIELDS="1")
            outputs = {}
            try:
                for variant, build in (("baseline", baseline_build),
                                       ("sw-reg128", candidate_build)):
                    binary = build / "bin" / f"{driver}_{precision}"
                    before = bench.fingerprints(binary)
                    report["fingerprints"][str(binary)] = before
                    for source_label, source in (("original", full),
                                                 ("changed", changed)):
                        output = root / f"{key}-{variant}-{source_label}.nc"
                        log = output.with_suffix(".log")
                        with log.open("w") as stream:
                            subprocess.run([str(binary), str(config), str(source),
                                            str(output)],
                                           env=env, stdout=stream,
                                           stderr=subprocess.STDOUT,
                                           timeout=120, check=True)
                        bench.compare(output, [output])
                        outputs[variant, source_label] = output
                    assert before == bench.fingerprints(binary)
                report["cases"][key] = {
                    source_label: bench.compare(outputs["baseline", source_label],
                                                [outputs["sw-reg128", source_label]])
                    for source_label in ("original", "changed")}
            except Exception as error:
                report["errors"][key] = str(error)
            (root / "results.json").write_text(json.dumps(report, indent=2))
            print(key, report["errors"].get(key, "EXACT"), flush=True)
report["completed"] = True
(root / "results.json").write_text(json.dumps(report, indent=2))
