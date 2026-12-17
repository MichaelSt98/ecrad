#!/usr/bin/env bash
# Clean, out-of-tree combined region/table/gas component build; no GPU needed.
set -euo pipefail
build=${1:?pass a NEW build-directory path}
src=$(git rev-parse --show-toplevel)
build=$(realpath -m "$build")
if [[ -e "$build" || "$build/" == "$src/"* ]]; then
  echo 'Build directory must not already exist or be inside the worktree' >&2
  exit 1
fi
if [[ -n $(git -C "$src" status --porcelain) ]]; then
  echo 'Source worktree must be clean before the build' >&2
  exit 1
fi
mkdir -p "$build/provenance"
module load prgenv/nvidia nvidia/24.5 netcdf4 cmake/3.28.3 ninja/1.11.1 python3
git -C "$src" rev-parse HEAD > "$build/provenance/revision.txt"
git -C "$src" rev-parse 'HEAD^{tree}' > "$build/provenance/tree.txt"
git -C "$src" status --short > "$build/provenance/status.txt"
nvfortran --version > "$build/provenance/compiler.txt"
cmake --version > "$build/provenance/cmake-version.txt"
ninja --version > "$build/provenance/ninja-version.txt"
nf-config --all > "$build/provenance/netcdf-config.txt"
( cd "$src" && git ls-files -z | xargs -0 sha256sum ) > "$build/provenance/source.sha256"
cmake -S "$src" -B "$build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DECRAD_ENABLE_PRIVATE_OPENACC=ON -DECRAD_PRIVATE_OPENACC_ARCH=cc80 \
  -DECRAD_PRIVATE_OPENACC_REGIONS_TEST=ON -DECRAD_PRIVATE_OPENACC_TABLES_TEST=ON \
  -DECRAD_PRIVATE_OPENACC_ECCKD_OPTICS_TEST=ON -DENABLE_TESTS=ON \
  -DENABLE_SINGLE_PRECISION=ON -DENABLE_BITIDENTITY_TESTING=OFF \
  -DENABLE_OMP=OFF -DENABLE_FIAT=OFF -DENABLE_FIELD_API=OFF \
  -Decbuild_DIR=/usr/local/apps/ecbuild/3.14.2/lib/cmake/ecbuild \
  -DECRAD_Fortran_FLAGS='-O3 -Mrecursive' > "$build/provenance/configure.log" 2>&1
targets=()
for p in sp dp; do
  targets+=("ecrad_acc_tripleclouds_regions_$p" "ecrad_acc_tripleclouds_regions_aba_$p"
    "ecrad_acc_ecckd_tables_$p" "ecrad_acc_ecckd_optics_$p"
    "ecrad_acc_ecckd_sw_host_$p" "ecrad_acc_ecckd_sw_refresh_$p"
    "ecrad_acc_ecckd_sw_units_$p" "ecrad_acc_gas_assert_units_$p")
done
cmake --build "$build" --parallel 8 --target "${targets[@]}" > "$build/provenance/build.log" 2>&1
ninja -C "$build" -t commands "${targets[@]}" > "$build/provenance/commands.txt"
python3 "$src/test/ifs/private_ecckd_sw_refresh_provenance.py" "$src" "$build" \
  > "$build/provenance/compile-check.txt"
( cd "$src" && sha256sum -c "$build/provenance/source.sha256" ) > "$build/provenance/source-check.txt"
if [[ -n $(git -C "$src" status --porcelain) ]]; then
  echo 'Source worktree changed during the build' >&2
  exit 1
fi
find "$build/openacc.sp" "$build/openacc.dp" -type f \( -name '*.o' -o -name '*.a' -o -name '*.mod' \) \
  -print0 | sort -z | xargs -0 sha256sum > "$build/provenance/objects.sha256"
for p in sp dp; do
  for name in tripleclouds_regions tripleclouds_regions_aba ecckd_tables ecckd_optics ecckd_sw_host ecckd_sw_refresh ecckd_sw_units gas_assert_units; do
    exe="$build/openacc.$p/ecrad_acc_${name}_$p"
    sha256sum "$exe" >> "$build/provenance/executables.sha256"
    ldd "$exe" > "$build/provenance/ldd-${name}-${p}.txt"
    if grep -q 'not found' "$build/provenance/ldd-${name}-${p}.txt"; then
      echo "Missing runtime dependency for $exe" >&2
      exit 1
    fi
  done
done
awk '/=> \// {print $3} /^\// {print $1}' "$build"/provenance/ldd-*.txt | sort -u \
  | xargs sha256sum > "$build/provenance/runtime-libraries.sha256"
find /usr/local/apps/ecbuild/3.14.2/share/ecbuild/cmake -type f -print0 | sort -z \
  | xargs -0 sha256sum > "$build/provenance/ecbuild.sha256"
sha256sum "$(readlink -f "$(command -v nvfortran)")" "$(readlink -f "$(command -v cmake)")" \
  "$(readlink -f "$(command -v ninja)")" "$(readlink -f "$(command -v python3)")" \
  /usr/local/apps/ecbuild/3.14.2/lib/cmake/ecbuild/ecbuild-config.cmake \
  "$build/CMakeCache.txt" "$build/compile_commands.json" "$build/provenance/commands.txt" \
  > "$build/provenance/toolchain.sha256"
echo "PASS clean build and provenance: $build"
