#!/usr/bin/env python3
# NEXTNESLite: the mapper numbers the KS2 build has (rtl/cart.sv, the
# instances outside `ifndef NES_LITE), as a bitmap for the menu firmware.
#   tools/lite_mappers.py > fw/lite_mappers.h
import re, os
s = open(os.path.join(os.path.dirname(__file__), '..', 'rtl', 'cart.sv')).read()
# drop the Lite-excluded blocks
s = re.sub(r'`ifndef NES_LITE.*?`endif', '', s, flags=re.S)
wires = {m.group(1): m.group(2) for m in re.finditer(r'wire (\w+_en) = (.*?);', s, re.S)}
nums = set()
for m in re.finditer(r'\.enable\s*\(([^\n]*)\),?\n', s):
    e = m.group(1)
    if 'exp_audioe' in e: continue          # the sound chips (their mappers count)
    for w, v in wires.items():
        if w in e: e += v
    nums |= {int(n) for n in re.findall(r'me\[(\d+)\]', e)}
bits = [0] * 8
for n in nums: bits[n >> 5] |= 1 << (n & 31)
print('// made by tools/lite_mappers.py from rtl/cart.sv: the mappers in the KS2 build')
print('// %d mappers: %s' % (len(nums), ' '.join(str(n) for n in sorted(nums))))
print('static const uint32_t lite_mappers[8] = { %s };' % ', '.join('0x%08X' % b for b in bits))
