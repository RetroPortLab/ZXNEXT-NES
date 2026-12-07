# Change "wire" to "reg" (or "output" to "output reg") in the declaration of each signal that an
# always block assigns (Verilator's PROCASSWIRE; Vivado refuses it too).  Input: Verilator's
# messages; the declaration is looked for inside the module that holds the assignment.
import re, sys
errs = set()
for l in open(sys.argv[1]):
    m = re.search(r"PROCASSWIRE: ([^:]+):(\d+):\d+:.*'([^']+)'", l)
    if m: errs.add((m.group(1), int(m.group(2)), m.group(3)))
byfile = {}
for f, n, s in errs: byfile.setdefault(f, []).append((n, s))
for f, items in byfile.items():
    lines = open(f).read().split('\n')
    mods = [i for i, l in enumerate(lines) if re.match(r'^\s*module\b', l)]
    fixed = set()
    for n, s in sorted(items):
        start = max([m for m in mods if m < n] or [0])
        end = min([m for m in mods if m > start] or [len(lines)])
        if (start, s) in fixed: continue
        ok = False
        for i in range(start, end):
            l = lines[i]
            code = l.split('//')[0]
            if not re.search(r'\b' + re.escape(s) + r'\b', code): continue
            m = re.match(r'^(\s*)wire\b(.*)$', l)
            if m and '=' not in code:
                lines[i] = m.group(1) + 'reg' + m.group(2) + '   // NESNext: reg (assigned in an always block)'
                ok = True; break
            m = re.match(r'^(\s*)output(\s+)(wire\s+)?(.*)$', l)
            if m and 'reg' not in code:
                lines[i] = m.group(1) + 'output' + m.group(2) + 'reg ' + m.group(4) + '   // NESNext: output reg'
                ok = True; break
        if ok: fixed.add((start, s))
        else: print('NOT FOUND', f, n, s)
    open(f, 'w').write('\n'.join(lines))
