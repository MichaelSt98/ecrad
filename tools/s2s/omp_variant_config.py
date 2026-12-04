"""Tuning/deviation config for the OpenMP-variant generator (M-A).

The unified dual-backend sources carry, next to each OpenACC construct, a
hand-written OpenMP counterpart.  Most counterparts are mechanically
derivable ("simple" regions: the table-driven translation reproduces them
byte for byte).  The rest deviate in recorded ways:

  D1  extra scalar/loop-index privates (PRIVATE(jcol, jg), FIRSTPRIVATE(..))
  D2  launch-shape/compiler tuning (THREAD_LIMIT, NUM_TEAMS; measured
      decisions -- see the ECRAD_TL_* macro block in each solver and the
      vL1d comment above the SW twin-only site)
  D3  the amdflang-only TARGET DATA persistence wrapper
  structural-end  the explicit END directive the combined ACC
      parallel-loop form does not need but the OMP form does
  WAIT-dropped    !$ACC WAIT has no OMP counterpart (implicit sync)

The facts are recorded HERE, once per construct site, as the raw source
slices of the OpenMP side:

  branch     the #elif defined(OMPGPU) branch lines ([] if no elif branch)
  appendage  following OpenMP-only cpp blocks (twin tuning, second EXIT
             DATA constructs, ...), guard scaffolding included
  ends       the trailing END block of the OMP construct

  appendage_lead_blanks (optional, default 0) records how many blank
  lines sat between the region's closing #endif and the appendage in the
  pre-retirement source; the resolver needs it to reproduce the blank
  layout of the product once the hand text (and with it the ambiguity
  about which blank belonged where) is gone.

Keyed by the ACC construct signature plus occurrence index so line drift
cannot silently remap an entry: a mismatching "acc" canonical text or a
slice that no longer matches the source is a hard gate failure, never a
silent rewrite.  Per-site pairing (generate_omp_variant.py) additionally
requires the recorded OpenMP constructs to pair with the region's ACC
constructs with zero MISMATCH verdicts, so the slices stay pinned to the
ACC side even after the hand OpenMP text is retired from the committed
sources (M-A retirement; the resolved product then comes from the ACC
side plus this config alone).

Generated from the source slices by
`generate_omp_variant.py --scaffold-config`; the "note" fields carry the
recorded deviation facts in words.
"""

CONFIG = {
    "radiation_mcica_gpoint_lw.F90": [
        {
         "head": 'ENTER DATA', "occurrence": 1,
         "acc": [
             'ENTER DATA CREATE(flux_up, flux_dn, flux_up_clear, flux_dn_clear, is_clear_sky_layer, sample_val, frac, frac_std, overlap_param, cum_cloud_cover, pair_cloud_cover, cum_product, ibegin, iend) ASYNC(1)',
         ],
         "branch": [
             '    !$OMP TARGET ENTER DATA MAP(ALLOC: flux_up, flux_dn, flux_up_clear, flux_dn_clear, &',
             '    !$OMP             is_clear_sky_layer, &',
             '    !$OMP             sample_val, frac, frac_std, overlap_param, cum_cloud_cover, &',
             '    !$OMP             pair_cloud_cover, cum_product, ibegin, iend)',
             '#if defined(__amdflang__)',
             '    !$OMP TARGET DATA MAP(PRESENT, ALLOC: i_band_from_reordered_g_lw, pdf_val, iseed, &',
             '    !$OMP             cloud_fraction, cloud_fractional_std, cloud_overlap_param, od, ssa, g, &',
             '    !$OMP             od_cloud, ssa_cloud, g_cloud, planck_hl, emission, albedo, cloud_cover_lw, &',
             '    !$OMP             lw_dn_surf_clear_g, lw_dn_surf_g, lw_up_clear, lw_dn_clear, lw_up, lw_dn)',
             '#endif',
         ],
         "appendage": [],
         "ends": [],
         "note":
             "D3: the __amdflang__ TARGET DATA persistence wrapper "
             "(present-map semantics, compiler-workaround inventory) rides "
             "inside the branch; ASYNC(1) has no OMP counterpart (target enter "
             "data is synchronous).",
        },
        {
         "head": 'ENTER DATA', "occurrence": 2,
         "acc": [
             'ENTER DATA CREATE(trans_clear, od_scaling, reflectance, transmittance, source_up, source_dn, tmp_work_source) ASYNC(1)',
         ],
         "branch": [
             '    !$OMP TARGET ENTER DATA MAP(ALLOC: trans_clear, od_scaling, &',
             '    !$OMP   reflectance, transmittance, source_up, source_dn, tmp_work_source)',
         ],
         "appendage": [],
         "ends": [],
         "note":
             "mechanical ENTER DATA translation, recorded because the branch "
             "wraps over two lines; ASYNC(1) dropped (implicit OMP "
             "synchronisation).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 8,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1)',
         ],
         "branch": [
             '    !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(jcol, jg) FIRSTPRIVATE(istartcol, iendcol, ng, nlev) &',
             '    !$OMP& THREAD_LIMIT(256)',
         ],
         "appendage": [],
         "ends": [
             '#if defined(OMPGPU)',
             '    !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "non-NVHPC path of the per-column cloud generator (NVHPC bypasses "
             "the whole block via cloud_generator_block_omp). D1: adds "
             "PRIVATE(jcol, jg); D2: FIRSTPRIVATE(istartcol, iendcol, ng, "
             "nlev) and unconditional THREAD_LIMIT(256).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 9,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1) VECTOR_LENGTH(128)',
         ],
         "branch": [
             '    !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(jcol, jg) &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '    !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) &',
             '    !$OMP& NUM_TEAMS(nteams) THREAD_LIMIT(1024)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '    !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(ECRAD_TL_LW_CLEAR)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '    !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "clear-sky kernel. D1: adds PRIVATE(jcol, jg); D2: "
             "FIRSTPRIVATE(...) plus per-compiler tuning: NVHPC "
             "NUM_TEAMS(nteams) THREAD_LIMIT(1024), other "
             "THREAD_LIMIT(ECRAD_TL_LW_CLEAR) (gfx950-tuned 512, else 1024; "
             "see the macro block at the top of the file).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 10,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1) VECTOR_LENGTH(128) PRESENT(ssa_cloud, g_cloud) PRIVATE(od_cloud_new, od_total, ssa_total, g_total, scat_od, jlev, i_cloud_top)',
         ],
         "branch": [
             '    !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(od_cloud_new, od_total, ssa_total, g_total, scat_od, &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '    !$OMP& jcol, jg, jlev, i_cloud_top) FIRSTPRIVATE(istartcol, iendcol, ng, nlev) &',
             '    !$OMP& NUM_TEAMS(nteams) THREAD_LIMIT(1024)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '    !$OMP& jcol, jg, jlev, i_cloud_top) FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(ECRAD_TL_LW_CLOUDY)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '    !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "cloudy kernel. D1: adds jcol, jg, jlev, i_cloud_top to the ACC "
             "PRIVATE list (the hand text splits the list across the "
             "appendage); D2: FIRSTPRIVATE(...) + NVHPC NUM_TEAMS(nteams) "
             "THREAD_LIMIT(1024), other THREAD_LIMIT(ECRAD_TL_LW_CLOUDY) "
             "(always 1024).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 11,
         "acc": [
             'PARALLEL LOOP GANG VECTOR DEFAULT(PRESENT) ASYNC(1) PRIVATE(sum_up, sum_up_clr)',
         ],
         "branch": [
             '      !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO PRIVATE(jcol, jg, sum_up, sum_up_clr) &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(128)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(16)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '      !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "derivative cum_product kernel (no COLLAPSE). D1: adds jcol, jg; "
             "D2: FIRSTPRIVATE(...) THREAD_LIMIT(128) NVHPC / 16 elsewhere.",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 12,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1) PRIVATE(sum_up, jlev)',
         ],
         "branch": [
             '      !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(jcol, jg, jlev, sum_up) &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) &',
             '      !$OMP& NUM_TEAMS(nteams) THREAD_LIMIT(1024)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(ECRAD_TL_LW_FLUXSUM)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '      !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "derivative two-pass kernel. D1: adds jcol, jg, jlev; D2: "
             "FIRSTPRIVATE + NVHPC NUM_TEAMS(nteams) THREAD_LIMIT(1024) / "
             "ECRAD_TL_LW_FLUXSUM.",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 13,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1) PRIVATE(sum_up)',
         ],
         "branch": [
             '      !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(jcol, jlev, jg, sum_up) &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(128)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(32)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '      !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "D1: adds jcol, jlev, jg; D2: FIRSTPRIVATE + "
             "THREAD_LIMIT(128)/(32).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 14,
         "acc": [
             'PARALLEL LOOP GANG VECTOR DEFAULT(PRESENT) ASYNC(1) PRIVATE(sum_up_clr)',
         ],
         "branch": [
             '      !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO PRIVATE(jcol, jg, sum_up_clr) &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(128)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(16)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '      !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "D1: adds jcol, jg; D2: FIRSTPRIVATE + THREAD_LIMIT(128)/(16).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 15,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1) PRIVATE(sum_up, jlev)',
         ],
         "branch": [
             '      !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(jcol, jg, jlev, sum_up) &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) &',
             '      !$OMP& NUM_TEAMS(nteams) THREAD_LIMIT(1024)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(ECRAD_TL_LW_FLUXSUM)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '      !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "second flux-sum kernel, identical shape to #12 "
             "(ECRAD_TL_LW_FLUXSUM).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 16,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1) PRIVATE(sum_up, weight)',
         ],
         "branch": [
             '      !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(jcol, jlev, jg, sum_up, weight) &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(128)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '      !$OMP& FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(32)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '      !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "derivative broadband sum. D1: adds jcol, jlev, jg, weight; D2: "
             "FIRSTPRIVATE + THREAD_LIMIT(128)/(32).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 17,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1) PRIVATE(total_cloud_cover, sum_up, sum_dn, sum_up_clr, sum_dn_clr)',
         ],
         "branch": [
             '    !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '    !$OMP& PRIVATE(total_cloud_cover, sum_up, sum_dn, sum_up_clr, sum_dn_clr) THREAD_LIMIT(128)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '    !$OMP& PRIVATE(total_cloud_cover, sum_up, sum_dn, sum_up_clr, sum_dn_clr) THREAD_LIMIT(32)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '    !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "broadband flux store. D1: FIRSTPRIVATE(istartcol, iendcol, ng, "
             "nlev); D2: per-compiler THREAD_LIMIT(128)/(32); PRIVATE list "
             "equals the ACC one (carried in the appendage, not the branch).",
        },
        {
         "head": 'EXIT DATA', "occurrence": 1,
         "acc": [
             'EXIT DATA DELETE(trans_clear, od_scaling, reflectance, transmittance, source_up, source_dn, tmp_work_source) ASYNC(1)',
             'EXIT DATA DELETE(flux_up, flux_dn, flux_up_clear, flux_dn_clear, is_clear_sky_layer, sample_val, frac, frac_std, overlap_param, cum_cloud_cover, pair_cloud_cover, cum_product, ibegin, iend) ASYNC(1)',
             'WAIT',
         ],
         "branch": [
             '    !$OMP TARGET EXIT DATA MAP(DELETE: trans_clear, od_scaling, &',
             '    !$OMP   reflectance, transmittance, source_up, source_dn, tmp_work_source)',
         ],
         "appendage": [
             '#if defined(OMPGPU)',
             '    !$OMP TARGET EXIT DATA MAP(DELETE: flux_up, flux_dn, flux_up_clear, flux_dn_clear, &',
             '    !$OMP             is_clear_sky_layer, &',
             '    !$OMP             sample_val, frac, frac_std, overlap_param, cum_cloud_cover, &',
             '    !$OMP             pair_cloud_cover, cum_product, ibegin, iend)',
             '#if defined(__amdflang__)',
             '    !$OMP END TARGET DATA',
             '#endif',
             '#endif',
         ],
         "appendage_lead_blanks": 1,
         "ends": [],
         "note":
             "the region holds TWO ACC EXIT DATA constructs plus !$ACC "
             "WAIT(1); the OMP side splits them across the branch and the "
             "following OMPGPU block (with the __amdflang__ END TARGET DATA). "
             "WAIT has no OMP counterpart (implicit sync). The "
             "host-scratch-lifetime comment on the ACC side is dropped with "
             "the branch in the resolved variant; its content is this note.",
        },
    ],
    "radiation_mcica_gpoint_sw.F90": [
        {
         "head": 'ENTER DATA', "occurrence": 1,
         "acc": [
             'ENTER DATA CREATE(ref_clear, trans_clear, ref_dir_clear, od_scaling, tmp_work_source, ref_dir, trans_dir_diff, trans_dir_dir, reflectance, transmittance) ASYNC(1)',
         ],
         "branch": [
             '!$OMP TARGET ENTER DATA MAP(ALLOC: ref_clear,  trans_clear, ref_dir_clear, &',
             '    !$OMP&   od_scaling, tmp_work_source,&',
             '    !$OMP&   ref_dir, trans_dir_diff, trans_dir_dir, reflectance, transmittance)',
         ],
         "appendage": [],
         "ends": [],
         "note":
             "S5 formatting irregularity kept verbatim: sentineled !$OMP& "
             "continuations and the double space in 'ref_clear, trans_clear'; "
             "otherwise the mechanical ENTER DATA translation. ASYNC(1) "
             "dropped.",
        },
        {
         "head": 'ENTER DATA', "occurrence": 2,
         "acc": [
             'ENTER DATA CREATE(flux_up, flux_dn_diffuse, flux_dn_direct, flux_up_clear, flux_dn_diffuse_clear, flux_dn_direct_clear, sample_val, frac, frac_std, overlap_param, cum_cloud_cover, pair_cloud_cover, cum_product, ibegin, iend) ASYNC(1)',
         ],
         "branch": [
             '    !$OMP TARGET ENTER DATA MAP(ALLOC: flux_up, flux_dn_diffuse, flux_dn_direct, &',
             '    !$OMP             flux_up_clear, flux_dn_diffuse_clear, flux_dn_direct_clear, &',
             '    !$OMP             sample_val, frac, frac_std, overlap_param, &',
             '    !$OMP             cum_cloud_cover, pair_cloud_cover, cum_product, ibegin, iend)',
             '#if defined(__amdflang__)',
             '    !$OMP TARGET DATA MAP(PRESENT, ALLOC: od, ssa, g, od_cloud, ssa_cloud, g_cloud, &',
             '    !$OMP             albedo_direct, albedo_diffuse, incoming_sw, pdf_val, iseed, cos_sza_col, &',
             '    !$OMP             cloud_fraction, cloud_fractional_std, cloud_overlap_param, &',
             '    !$OMP             i_band_from_reordered_g_sw, cloud_cover_sw, &',
             '    !$OMP             sw_dn_diffuse_surf_clear_g, sw_dn_direct_surf_clear_g, &',
             '    !$OMP             sw_dn_diffuse_surf_g, sw_dn_direct_surf_g, &',
             '    !$OMP             sw_up_clear, sw_dn_clear, sw_up, sw_dn)',
             '#endif',
         ],
         "appendage": [],
         "ends": [],
         "note":
             "D3: __amdflang__ TARGET DATA persistence wrapper inside the "
             "branch; ASYNC(1) dropped (implicit OMP synchronisation).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 7,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1)',
         ],
         "branch": [
             '    !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(jcol, jg) FIRSTPRIVATE(istartcol, iendcol, ng, nlev) &',
             '    !$OMP& THREAD_LIMIT(512)',
         ],
         "appendage": [],
         "ends": [
             '#if defined(OMPGPU)',
             '    !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "non-NVHPC path of the per-column cloud generator (NVHPC bypasses "
             "via cloud_generator_block_omp). D1: adds PRIVATE(jcol, jg); D2: "
             "FIRSTPRIVATE(...) and unconditional THREAD_LIMIT(512).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 8,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1) VECTOR_LENGTH(128) PRIVATE(cos_sza, gamma1, gamma2, gamma3, od_total, ssa_total, g_total, jlev)',
         ],
         "branch": [
             '    !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(cos_sza, gamma1, gamma2, gamma3, od_total, &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '    !$OMP& ssa_total, g_total, jcol, jg, jlev) FIRSTPRIVATE(istartcol, iendcol, ng, nlev) &',
             '    !$OMP& NUM_TEAMS(nteams) THREAD_LIMIT(1024)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '    !$OMP& ssa_total, g_total, jcol, jg, jlev) FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(ECRAD_TL_SW_CLEAR)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '    !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "clear-sky kernel. D1: adds jcol, jg (hand splits the PRIVATE "
             "list); D2: FIRSTPRIVATE + NVHPC NUM_TEAMS(nteams) "
             "THREAD_LIMIT(1024), other THREAD_LIMIT(ECRAD_TL_SW_CLEAR) "
             "(gfx950-tuned 256, else 1024).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 9,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1) VECTOR_LENGTH(128) PRIVATE(cos_sza, od_cloud_new, od_total, ssa_total, g_total, scat_od, jlev)',
         ],
         "branch": [
             '    !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(cos_sza, od_cloud_new, od_total, &',
         ],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '    !$OMP& ssa_total, g_total, scat_od, jcol, jg, jlev) FIRSTPRIVATE(istartcol, iendcol, ng, nlev) &',
             '    !$OMP& NUM_TEAMS(nteams) THREAD_LIMIT(1024)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '    !$OMP& ssa_total, g_total, scat_od, jcol, jg, jlev) FIRSTPRIVATE(istartcol, iendcol, ng, nlev) THREAD_LIMIT(ECRAD_TL_SW_CLOUDY)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '    !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "cloudy kernel. D1: adds jcol, jg (hand splits the PRIVATE list); "
             "D2: FIRSTPRIVATE + NVHPC NUM_TEAMS(nteams) THREAD_LIMIT(1024), "
             "other THREAD_LIMIT(ECRAD_TL_SW_CLOUDY) (always 1024).",
        },
        {
         "head": 'PARALLEL LOOP', "occurrence": 10,
         "acc": [
             'PARALLEL LOOP GANG VECTOR COLLAPSE(2) DEFAULT(PRESENT) ASYNC(1) PRIVATE(cos_sza, sum_dn_diffuse, sum_dn_direct, sum_up)',
         ],
         "branch": [],
         "appendage": [
             '#ifdef __NVCOMPILER',
             '#if defined(OMPGPU)',
             '    !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(cos_sza, sum_dn_diffuse, sum_dn_direct, sum_up) THREAD_LIMIT(128)',
             '#endif',
             '#else',
             '#if defined(OMPGPU)',
             '    !$OMP TARGET TEAMS DISTRIBUTE PARALLEL DO COLLAPSE(2) PRIVATE(cos_sza, sum_dn_diffuse, sum_dn_direct, sum_up) THREAD_LIMIT(16)',
             '#endif',
             '#endif',
         ],
         "ends": [
             '#if defined(OMPGPU)',
             '    !$OMP END TARGET TEAMS DISTRIBUTE PARALLEL DO',
             '#endif',
         ],
         "note":
             "S3 twin-only site: no #elif branch, the whole OMP construct "
             "lives in the __NVCOMPILER twin blocks. D2 only: per-compiler "
             "THREAD_LIMIT(128)/(16); PRIVATE equals the ACC list. The small "
             "non-NVHPC value is the recorded vL1d cache-blocking decision "
             "(see the comment above the site in the source).",
        },
        {
         "head": 'EXIT DATA', "occurrence": 1,
         "acc": [
             'EXIT DATA DELETE(flux_up, flux_dn_diffuse, flux_dn_direct, flux_up_clear, flux_dn_diffuse_clear, flux_dn_direct_clear, sample_val, frac, frac_std, overlap_param, cum_cloud_cover, pair_cloud_cover, cum_product, ibegin, iend) ASYNC(1)',
             'EXIT DATA DELETE(ref_clear, trans_clear, ref_dir_clear, od_scaling, tmp_work_source, ref_dir, trans_dir_diff, trans_dir_dir, reflectance, transmittance) ASYNC(1)',
             'WAIT',
         ],
         "branch": [
             '    !$OMP TARGET EXIT DATA MAP(DELETE: flux_up, flux_dn_diffuse, flux_dn_direct, &',
             '    !$OMP             flux_up_clear, flux_dn_diffuse_clear, flux_dn_direct_clear, &',
             '    !$OMP             sample_val, frac, frac_std, overlap_param, &',
             '    !$OMP             cum_cloud_cover, pair_cloud_cover, cum_product, ibegin, iend)',
         ],
         "appendage": [
             '#if defined(OMPGPU)',
             '    !$OMP TARGET EXIT DATA MAP(DELETE: ref_clear,  trans_clear, ref_dir_clear, &',
             '    !$OMP&   od_scaling, tmp_work_source,&',
             '    !$OMP&   ref_dir, trans_dir_diff, trans_dir_dir, reflectance, transmittance)',
             '#if defined(__amdflang__)',
             '    !$OMP END TARGET DATA',
             '#endif',
             '#endif',
         ],
         "appendage_lead_blanks": 1,
         "ends": [],
         "note":
             "two ACC EXIT DATA constructs plus !$ACC WAIT(1) against two OMP "
             "EXIT DATA constructs (branch + following OMPGPU block with the "
             "__amdflang__ END TARGET DATA); WAIT dropped (implicit sync).",
        },
    ],
}

# Backend-variant model per source file (generate_omp_variant.py).
#
#   "retired"  unified dual-backend source whose hand OpenMP text M-A
#              retired; resolve reconstructs the OpenMP side from the
#              translation plus the CONFIG slices above (guard+elif
#              sites, structural ENDs re-inserted after the loop body).
#   "derived"  source that never carried hand OpenMP text (M-B
#              Tripleclouds family); resolve translates every ACC
#              construct in place, keeps the guarded device path
#              unconditionally and drops host `#else` branches.  A
#              per-file CONFIG section may still record per-construct
#              OpenMP slices ("omp" lines) for sites where the mechanical
#              translation is not sufficient; sections start empty.
MODEL = {
    "radiation_tripleclouds_lw.F90": "derived",
    "radiation_tripleclouds_sw.F90": "derived",
    "radiation_tc_lw_kernels.F90": "derived",
    "radiation_tc_sw_kernels.F90": "derived",
    "radiation_regions.F90": "derived",
    "radiation_overlap.F90": "derived",
}

# Per-construct OpenMP overrides for derived-model files, keyed by
# ("head", occurrence) with occurrence counted over the file's ACC
# constructs in source order.  "acc" pins the construct signature
# (drift is a hard gate failure); "omp" is the recorded OpenMP line
# slice that replaces the mechanical translation.
DERIVED_CONFIG = {}

