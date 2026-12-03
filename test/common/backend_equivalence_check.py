#!/usr/bin/env python3
"""Backend-equivalence checker for the M2 g-point solver unification.

For each backend config, preprocesses an original file (acc_gpoint / omp)
and the merged file with a mini-cpp, normalises known renames, and diffs
the ACTIVE CODE (non-directive, non-cpp lines).  Also compares active
directive-line multisets per file to catch lost kernels.

Usage: check_equiv.py
Exits nonzero on any unexplained difference.
"""
import re, sys, itertools
from collections import Counter

DIR_RE = re.compile(r'^\s*!\$(ACC|OMP)(&|\s|$)')
CPP_RE = re.compile(r'^\s*#\s*(\w+)\s*(.*)$')

CONFIGS = {
    # name: macro set (defined == truthy)
    'acc-nvhpc'   : {'_OPENACC': 1, '__NVCOMPILER': 1},
    'omp-nvhpc'   : {'OMPGPU': 1, '_OPENMP': 1, '__NVCOMPILER': 1},
    'omp-amd950'  : {'OMPGPU': 1, '_OPENMP': 1, '__amdflang__': 1,
                     'ECRAD_AMDGPU_ARCH': 950},
    'omp-amd-other': {'OMPGPU': 1, '_OPENMP': 1, '__amdflang__': 1,
                      'ECRAD_AMDGPU_ARCH': 1100},
    'cpu-nvhpc'   : {'__NVCOMPILER': 1},
    'cpu-gnu'     : {},
}
# macros are evaluated within one config; TL defaults resolved after
# conditional blocks (they're #ifndef guarded defines) - emulate by
# pre-seeding defaults for configs where the file didn't define them.

def eval_expr(expr, macros):
    expr = expr.strip()
    if not expr:  # bare #if
        return False
    e = expr
    # substitute defined(X) -> 1/0, bare X -> value
    def defrepl(m):
        return '1' if m.group(1) in macros else '0'
    e = re.sub(r'defined\s*\(\s*(\w+)\s*\)', defrepl, e)
    e = re.sub(r'defined\s+(\w+)', defrepl, e)
    # remaining bare identifiers -> their macro value or 0
    def bare(m):
        name = m.group(0)
        if name in macros: return str(macros[name])
        if name in ('true','false'): return name
        return '0'
    e = re.sub(r'\b[A-Za-z_]\w*\b', bare, e)
    e = e.replace('&&', ' and ').replace('||', ' or ').replace('!', ' not ')
    try:
        return bool(eval(e, {'__builtins__': {}}, {'true': 1, 'false': 0}))
    except Exception:
        raise SystemExit(f'cannot evaluate: {expr!r} -> {e!r}')

def preprocess(lines, macros):
    """Return active lines with cpp removed."""
    out = []
    # stack entries: [parent_active, taken_any, currently_active]
    stack = []
    def active():
        return all(s[2] for s in stack)
    for line in lines:
        m = CPP_RE.match(line)
        if m:
            op, arg = m.group(1), m.group(2).strip()
            if op in ('if', 'ifdef', 'ifndef'):
                parent = active()
                if op == 'ifdef':
                    cond = arg.split()[0] in macros if arg else False
                elif op == 'ifndef':
                    cond = not (arg.split()[0] in macros if arg else False)
                else:
                    cond = eval_expr(arg, macros)
                cur = parent and cond
                stack.append([parent, cur, cur])
            elif op == 'elif':
                s = stack[-1]
                if s[1]:
                    s[2] = False
                else:
                    s[2] = s[0] and eval_expr(arg, macros)
                    s[1] = s[2]
            elif op == 'else':
                s = stack[-1]
                s[2] = s[0] and not s[1]
                s[1] = True
            elif op == 'endif':
                stack.pop()
            elif op in ('define', 'undef', 'include'):
                # track TL defaults crudely: treat #define X Y as setting X
                if op == 'define':
                    mm = re.match(r'(\w+)(?:\s+(.*))?$', arg)
                    if mm and mm.group(2) is not None:
                        val = mm.group(2).strip()
                        if val.isdigit():
                            macros[mm.group(1)] = int(val)
                        elif val == mm.group(1):  # self-guard, ignore
                            pass
                        else:
                            macros[mm.group(1)] = 1
                    elif mm:
                        macros[mm.group(1)] = 1
            continue
        if active():
            out.append(line)
    if stack:
        raise SystemExit('unbalanced cpp in input')
    return out

def normalize(lines):
    """Rename + neutralise for cross-file comparison."""
    res = []
    for l in lines:
        if DIR_RE.match(l):
            res.append('<<DIR>>\n')
            continue
        s = l.rstrip('\n')
        s = s.replace('integer(jpim)', 'integer')
        s = s.replace('radiation_mcica_acc_gpoint_', 'radiation_mcica_MOD_')
        s = s.replace('radiation_mcica_omp_', 'radiation_mcica_MOD_')
        s = s.replace('radiation_mcica_gpoint_', 'radiation_mcica_MOD_')
        s = s.replace('solver_mcica_acc_gpoint_', 'solver_mcica_MOD_')
        s = s.replace('solver_mcica_omp_', 'solver_mcica_MOD_')
        s = s.replace('solver_mcica_gpoint_', 'solver_mcica_MOD_')
        s = s.replace('_acc_gpoint', '_omp')
        s = re.sub(r'McICA (ACC|OMP|g-point solver) requires', 'McICA Z requires', s)
        s = ' '.join(s.split())  # collapse whitespace for comparison
        res.append(s + '\n')
    return res

def load(path):
    lines = open(path).readlines()
    # strip file header: everything before '#include "ecrad_config.h"'
    for i, l in enumerate(lines):
        if 'ecrad_config.h' in l:
            return lines[i:]
    raise SystemExit(f'no ecrad_config.h in {path}')

# Meaningful comparison pairs: (merged, original, config).  Cross-backend
# configs (e.g. merged in ACC mode vs the OMP original) are skipped: the
# per-backend files legitimately differ there by design.
def pairs_for(v):
    m = f'radiation/radiation_mcica_gpoint_{v}.F90'
    a = f'radiation/radiation_mcica_acc_gpoint_{v}.F90'
    o = f'radiation/radiation_mcica_omp_{v}.F90'
    return [(m, a, 'acc-nvhpc'), (m, a, 'cpu-nvhpc'), (m, a, 'cpu-gnu'),
            (m, o, 'omp-nvhpc'), (m, o, 'omp-amd950'), (m, o, 'omp-amd-other'),
            (m, o, 'cpu-nvhpc'), (m, o, 'cpu-gnu')]

fail = 0
for v in ('lw', 'sw'):
    for merged_p, orig_p, cfg_name in pairs_for(v):
        mact = preprocess(load(merged_p), dict(CONFIGS[cfg_name]))
        oact = preprocess(load(orig_p), dict(CONFIGS[cfg_name]))
        mnorm = normalize(mact)
        onorm = normalize(oact)
        # code-only comparison (ignore blank-line placement and comments,
        # whose placement was reviewed manually during the merge)
        mcode = [l for l in mnorm if l != '<<DIR>>\n' and l.strip() and not l.strip().startswith('!')]
        ocode = [l for l in onorm if l != '<<DIR>>\n' and l.strip() and not l.strip().startswith('!')]
        md = Counter(mcode) - Counter(ocode)
        od = Counter(ocode) - Counter(mcode)
        mdir = Counter(l.strip() for l in mact if DIR_RE.match(l))
        odir = Counter(l.strip() for l in oact if DIR_RE.match(l))
        status = 'OK'
        msgs = []
        if md or od:
            status = 'CODE-DIFF'
            fail += 1
            msgs.append(f'  merged-only: {sum(md.values())} lines, orig-only: {sum(od.values())} lines')
            shown = 0
            for l, n in sorted(md.items()):
                if shown < 6: msgs.append(f'   M| {l.rstrip()[:110]}'); shown += 1
            shown = 0
            for l, n in sorted(od.items()):
                if shown < 6: msgs.append(f'   O| {l.rstrip()[:110]}'); shown += 1
        # directive multiset difference only when the config activates this
        # original's backend
        kind = 'acc' if 'acc_gpoint' in orig_p else 'omp'
        owns = (kind == 'acc' and cfg_name == 'acc-nvhpc') or \
               (kind == 'omp' and cfg_name.startswith('omp-'))
        if owns:
            exp = 'ACC' if kind == 'acc' else 'OMP'
            mdir_b = Counter({k: v for k, v in mdir.items() if exp in k})
            odir_b = Counter({k: v for k, v in odir.items() if exp in k})
            if mdir_b != odir_b:
                status = 'DIR-DIFF'
                fail += 1
                miss = odir_b - mdir_b
                extra = mdir_b - odir_b
                for k, n in sorted(miss.items()): msgs.append(f'   lost: {k[:90]} x{n}')
                for k, n in sorted(extra.items()): msgs.append(f'   new : {k[:90]} x{n}')
        print(f'{merged_p.split("/")[-1]:44s} vs {orig_p.split("/")[-1]:40s} {cfg_name:14s} {status}')
        for m in msgs: print(m)
print('FAIL' if fail else 'ALL OK')
sys.exit(1 if fail else 0)
