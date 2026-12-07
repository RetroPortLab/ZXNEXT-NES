// NESNext input: PS/2 keyboard, Next membrane keyboard, buttons.
//
// The keys held make the buttons of NES pad 1 (KBD_PADS, OR-ed with the
// joysticks in the core): the arrows, X = A, Z = B, Enter = Start, Space or a
// Shift = Select.  The Next's membrane keys are first made into the PS/2 keys
// a PC keyboard would send for them (so the two keyboards are one).
// While the menu is open keys drive the menu instead.
//
// GPL-2.0-or-later
#include "lib.h"
#include "hw.h"
#include "input.h"
#include "osd.h"

// ------------------------------------------------------------ to the core: pad 1
static uint32_t keys_down[16];  // 512 bits: code | extended << 8

static int down_(int c) { return (keys_down[(c >> 5) & 15] >> (c & 31)) & 1; }

// NESNext 0.6: the keys for A, B, Select and Start can be changed (the
// menu's Keyboard page).  At their defaults (X, Z, Space, Enter) the other
// keys 0.5 had work too: K, J, the Shifts and Tab, the number pad's Enter.
static const uint16_t key_default[4] = { 0x22, 0x1A, 0x29, 0x5A };
uint16_t kbd_keys[4] = { 0x22, 0x1A, 0x29, 0x5A };

// NES order: bit 0 A, 1 B, 2 Select, 3 Start, 4 Up, 5 Down, 6 Left, 7 Right
static void pads_update(void)
{
	static uint32_t last = 0xFFFFFFFFu;
	uint32_t p = 0;
	int d0 = kbd_keys[0] == key_default[0], d1 = kbd_keys[1] == key_default[1];
	int d2 = kbd_keys[2] == key_default[2], d3 = kbd_keys[3] == key_default[3];
	if (down_(kbd_keys[0]) || (d0 && down_(0x42)))                                  p |= 0x01;   // A (X; K)
	if (down_(kbd_keys[1]) || (d1 && down_(0x3B)))                                  p |= 0x02;   // B (Z; J)
	if (down_(kbd_keys[2]) || (d2 && (down_(0x12) || down_(0x59) || down_(0x0D)))) p |= 0x04;   // Select (Space; Shift, Tab)
	if (down_(kbd_keys[3]) || (d3 && down_(0x15A)))                                 p |= 0x08;   // Start (Enter)
	if (down_(0x175) || down_(0x75))                                  p |= 0x10;   // Up (and the number pad's)
	if (down_(0x172) || down_(0x72))                                  p |= 0x20;
	if (down_(0x16B) || down_(0x6B))                                  p |= 0x40;
	if (down_(0x174) || down_(0x74))                                  p |= 0x80;
	if (p != last) { last = p; KBD_PADS = p; }
}

static void core_key(int code, int down)
{
	uint32_t bit = 1u << (code & 31), *w = &keys_down[(code >> 5) & 15];
	if (down) *w |= bit; else { if (!(*w & bit)) return; *w &= ~bit; }
	pads_update();
}

void input_release_all(void)
{
	for (int i = 0; i < 16; i++) keys_down[i] = 0;
	pads_update();
}

#define EXT(c) (0x100 | (c))

// ------------------------------------------------------------ menu key queue
static uint16_t mq[16];
static uint8_t mq_r, mq_w;

static void menu_push(uint16_t k) { uint8_t n = (mq_w + 1) & 15; if (n != mq_r) { mq[mq_w] = k; mq_w = n; } }
void input_menu_push(int k) { menu_push((uint16_t)k); }
int input_menu_key(void) { if (mq_r == mq_w) return 0; int k = mq[mq_r]; mq_r = (mq_r + 1) & 15; return k; }

static int hotkey_menu;
static int hotkey_reset;
int input_take_menu_toggle(void) { int r = hotkey_menu; hotkey_menu = 0; return r; }
void input_menu_toggle(void) { hotkey_menu = 1; }
int input_take_reset(void)       { int r = hotkey_reset; hotkey_reset = 0; return r; }

// PS/2 set 2 code -> character for the menu (jumping in file lists)
static char ps2_chr(int c)
{
	static const struct { uint8_t c; char ch; } t[] = {
		{0x1C,'a'},{0x32,'b'},{0x21,'c'},{0x23,'d'},{0x24,'e'},{0x2B,'f'},{0x34,'g'},{0x33,'h'},{0x43,'i'},
		{0x3B,'j'},{0x42,'k'},{0x4B,'l'},{0x3A,'m'},{0x31,'n'},{0x44,'o'},{0x4D,'p'},{0x15,'q'},{0x2D,'r'},
		{0x1B,'s'},{0x2C,'t'},{0x3C,'u'},{0x2A,'v'},{0x1D,'w'},{0x22,'x'},{0x35,'y'},{0x1A,'z'},
		{0x45,'0'},{0x16,'1'},{0x1E,'2'},{0x26,'3'},{0x25,'4'},{0x2E,'5'},{0x36,'6'},{0x3D,'7'},{0x3E,'8'},{0x46,'9'},
	};
	for (unsigned i = 0; i < sizeof(t) / sizeof(t[0]); i++) if (t[i].c == c) return t[i].ch;
	return 0;
}

// the menu's Keyboard page listening for a key: the next one pressed (Esc
// gives up)
static int cap_on, cap_code;
void input_key_capture(int on) { cap_on = on; cap_code = 0; }
int  input_key_captured(void) { int c = cap_code; if (c) { cap_code = 0; cap_on = 0; } return c; }
void input_keys_default(void) { for (int i = 0; i < 4; i++) kbd_keys[i] = key_default[i]; }

// a key's name for the menu
void input_key_name(int code, char *out)
{
	static const struct { uint16_t c; const char *n; } t[] = {
		{0x29,"Space"},{0x5A,"Enter"},{0x15A,"Pad Enter"},{0x0D,"Tab"},{0x12,"Shift"},{0x59,"R Shift"},
		{0x14,"Ctrl"},{0x114,"R Ctrl"},{0x11,"Alt"},{0x111,"R Alt"},{0x66,"Backspace"},{0x58,"Caps Lock"},
		{0x41,","},{0x49,"."},{0x4A,"/"},{0x4C,";"},{0x52,"'"},{0x54,"["},{0x5B,"]"},{0x4E,"-"},{0x55,"="},
		{0x0E,"`"},{0x5D,"#"},{0x61,"\\"},{0x70,"Pad 0"},{0x69,"Pad 1"},{0x7A,"Pad 3"},{0x6C,"Pad 7"},{0x7D,"Pad 9"},
		{0x73,"Pad 5"},{0x71,"Pad ."},{0x79,"Pad +"},{0x7B,"Pad -"},{0x7C,"Pad *"},{0x14A,"Pad /"},
		{0x170,"Insert"},{0x171,"Delete"},{0x16C,"Home"},{0x169,"End"},{0x17D,"Page Up"},{0x17A,"Page Down"},
	};
	for (unsigned i = 0; i < sizeof(t) / sizeof(t[0]); i++) if (t[i].c == code) { strcpy(out, t[i].n); return; }
	char ch = (code < 0x100) ? ps2_chr(code) : 0;
	if (ch) { out[0] = (ch >= 'a' && ch <= 'z') ? ch - 32 : ch; out[1] = 0; return; }
	snprintf_(out, 12, "key %03X", code);
}

// a key, as PS/2 code (EXT() for the E0 ones): to the menu or to the NES pad
static void key_event(int code, int down)
{
	if (osd_visible() && cap_on) {
		if (!down) return;
		// (the arrows stay the d-pad, and Esc, Backspace give up)
		if (code == 0x76 || code == 0x66) { cap_code = -1; return; }
		if (code == EXT(0x75) || code == EXT(0x72) || code == EXT(0x6B) || code == EXT(0x74) || code == 0x07) return;
		cap_code = code;
		return;
	}
	if (osd_visible()) {
		if (!down) return;
		switch (code) {
		case EXT(0x75): menu_push(MK_UP); break;
		case EXT(0x72): menu_push(MK_DOWN); break;
		case EXT(0x6B): menu_push(MK_LEFT); break;
		case EXT(0x74): menu_push(MK_RIGHT); break;
		case 0x5A: case EXT(0x5A): case 0x29: menu_push(MK_ENTER); break;
		case 0x76: menu_push(MK_ESC); break;
		case 0x66: menu_push(MK_BACK); break;
		default: { char ch = ps2_chr(code); if (ch) menu_push((uint8_t)ch); } break;
		}
		return;
	}
	core_key(code, down);
}

// ------------------------------------------------------------ PS/2 keyboard
// set 2 bytes: E0 = extended, F0 = release.  F12 opens the menu.  Pause
// (E1 14 77 E1 F0 14 F0 77) is one press of extended 77, as MiSTer reports it.
static int ps2_e0, ps2_f0, ps2_e1;

static void ps2_kbd_byte(uint8_t b)
{
	if (ps2_e1) { if (--ps2_e1 == 0) key_event(EXT(0x77), 1); return; }
	if (b == 0xE1) { ps2_e1 = 7; return; }
	if (b == 0xE0) { ps2_e0 = 1; return; }
	if (b == 0xF0) { ps2_f0 = 1; return; }
	if (b == 0xAA || b == 0xFA || b == 0xEE || b == 0xFE || b == 0x00 || b == 0xFF) { ps2_e0 = ps2_f0 = 0; return; }
	int down = !ps2_f0, code = (ps2_e0 ? 0x100 : 0) | b;
	ps2_e0 = ps2_f0 = 0;
	if (code == 0x07) { if (down) hotkey_menu = 1; return; }          // F12: menu
	if (code == EXT(0x12) || code == EXT(0x59)) return;               // fake shifts around E0 keys
	key_event(code, down);
}

// ------------------------------------------------------------ PS/2 devices
// keyboard on either channel of the Next's PS/2 socket (a mouse is ignored)
enum { DEV_NONE, DEV_KBD, DEV_MOUSE };
static uint8_t ps2_role[2] = { DEV_KBD, DEV_NONE };

static uint32_t ps2_fifo(int ch) { return ch ? PS2_MOUSE : PS2_KBD; }
static void ps2_flush(int ch) { while (ps2_fifo(ch) & 0x100) ; }

static int ps2_recv(int ch, uint32_t ms)
{
	uint32_t t = millis(), v;
	do { if ((v = ps2_fifo(ch)) & 0x100) return v & 0xFF; } while (millis() - t < ms);
	return -1;
}

static int ps2_send(int ch, uint8_t v)
{
	const uint32_t CLK = 1u << ch, DAT = 4u << ch;
	uint32_t t;
	PS2_LINES = CLK;
	delay_ms(1);
	PS2_LINES = CLK | DAT;
	PS2_LINES = DAT;
	int par = 1;
	for (int i = 0; i < 10; i++) {
		int bit = (i < 8) ? (v >> i) & 1 : (i == 8) ? par : 1;
		if (i < 8) par ^= bit;
		t = millis();
		while (PS2_LINES & CLK) if (millis() - t > 30) goto fail;
		PS2_LINES = bit ? 0 : DAT;
		t = millis();
		while (!(PS2_LINES & CLK)) if (millis() - t > 30) goto fail;
	}
	PS2_LINES = 0;
	t = millis();
	while (PS2_LINES & DAT) if (millis() - t > 30) goto fail;
	t = millis();
	while ((PS2_LINES & (CLK | DAT)) != (CLK | DAT)) if (millis() - t > 30) break;
	return 1;
fail:
	PS2_LINES = 0;
	return 0;
}

static int ps2_cmd(int ch, uint8_t v)
{
	for (int tries = 0; tries < 2; tries++) {
		ps2_flush(ch);
		if (!ps2_send(ch, v)) return 0;
		int r;
		uint32_t t = millis();
		while ((r = ps2_recv(ch, 30)) >= 0 && millis() - t < 60) {
			if (r == 0xFA) return 1;
			if (r == 0xFE) break;
		}
	}
	return 0;
}

static void ps2_probe(int ch)
{
	if (!ps2_cmd(ch, 0xFF)) {
		printf_("ps2: channel %d empty\n", ch);
		if (ch == 1) ps2_role[ch] = DEV_NONE;
		return;
	}
	int r = -1;
	uint32_t t = millis();
	while (millis() - t < 1500 && (r = ps2_recv(ch, 50)) != 0xAA) ;
	if (r != 0xAA) return;
	if (ps2_recv(ch, 60) == 0x00) { ps2_role[ch] = DEV_MOUSE; printf_("ps2: mouse on channel %d (not used)\n", ch); }
	else { ps2_role[ch] = DEV_KBD; printf_("ps2: keyboard on channel %d\n", ch); }
}

static uint8_t ps2_last[2];
static uint32_t ps2_last_t[2];

static void ps2_byte(int ch, uint8_t b)
{
	uint32_t now = millis();
	int plugged_mouse = ps2_last[ch] == 0xAA && b == 0x00 && now - ps2_last_t[ch] < 60;
	ps2_last[ch] = b; ps2_last_t[ch] = now;
	if (plugged_mouse) { ps2_role[ch] = DEV_MOUSE; return; }
	if (ps2_role[ch] == DEV_MOUSE) return;
	if (ps2_role[ch] == DEV_NONE) ps2_role[ch] = DEV_KBD;
	ps2_kbd_byte(b);
}

// ------------------------------------------------------------ Next membrane
// bit = row*7 + col.  Rows/columns as on the Next (columns 0-4, then 5, 6;
// checked against hoglet's BeebFpga kbd_spec_next.vhd, which uses them):
//   row0 CS Z X C V | EXTEND    UP
//   row1 A S D F G  | CAPSLOCK  GRAPH
//   row2 Q W E R T  | TRUE      INV
//   row3 1 2 3 4 5  | BREAK     EDIT
//   row4 0 9 8 7 6  | ;         "
//   row5 P O I U Y  | ,         .
//   row6 EN L K J H | DELETE    RIGHT
//   row7 SP SS M N B| LEFT      DOWN
//
// CAPS SHIFT and SYMBOL SHIFT are the PC's Shifts (Select).  The Next's extra
// keys: the cursors, DELETE = BackSpace (menu: back), EDIT = Esc, BREAK = Scroll Lock.
// EXTEND + 1..0 = F1..F10, EXTEND + ENTER = the menu.
#define K(r,c) ((r)*7+(c))
#define SFT 0x200                       // with the PC shift
static const uint16_t memb_map[56] = {
	[K(0,0)]=0x12, [K(0,1)]=0x1A, [K(0,2)]=0x22, [K(0,3)]=0x21, [K(0,4)]=0x2A, [K(0,5)]=0,       [K(0,6)]=EXT(0x75),
	[K(1,0)]=0x1C, [K(1,1)]=0x1B, [K(1,2)]=0x23, [K(1,3)]=0x2B, [K(1,4)]=0x34, [K(1,5)]=0x58,    [K(1,6)]=0x14,
	[K(2,0)]=0x15, [K(2,1)]=0x1D, [K(2,2)]=0x24, [K(2,3)]=0x2D, [K(2,4)]=0x2C, [K(2,5)]=0x0D,    [K(2,6)]=EXT(0x71),
	[K(3,0)]=0x16, [K(3,1)]=0x1E, [K(3,2)]=0x26, [K(3,3)]=0x25, [K(3,4)]=0x2E, [K(3,5)]=0x7E,    [K(3,6)]=0x76,
	[K(4,0)]=0x45, [K(4,1)]=0x46, [K(4,2)]=0x3E, [K(4,3)]=0x3D, [K(4,4)]=0x36, [K(4,5)]=0x4C,    [K(4,6)]=0x1E|SFT,
	[K(5,0)]=0x4D, [K(5,1)]=0x44, [K(5,2)]=0x43, [K(5,3)]=0x3C, [K(5,4)]=0x35, [K(5,5)]=0x41,    [K(5,6)]=0x49,
	[K(6,0)]=0x5A, [K(6,1)]=0x4B, [K(6,2)]=0x42, [K(6,3)]=0x3B, [K(6,4)]=0x33, [K(6,5)]=0x66,    [K(6,6)]=EXT(0x74),
	[K(7,0)]=0x29, [K(7,1)]=0x59,    [K(7,2)]=0x3A, [K(7,3)]=0x31, [K(7,4)]=0x32, [K(7,5)]=EXT(0x6B),[K(7,6)]=EXT(0x72),
};
// EXTEND + 1..0: F1..F10
static const uint8_t memb_fkey[10] = { 0x05,0x06,0x04,0x0C,0x03,0x0B,0x83,0x0A,0x01,0x09 };

static uint64_t memb_prev;
static uint16_t memb_sent[56];          // what was sent for each key while held (0xFFFF = nothing)
static int memb_shift_n;                // keys holding the made-up PC shift

static void memb_press(uint16_t k)
{
	if (k & SFT) { if (memb_shift_n++ == 0) key_event(0x12, 1); }
	key_event(k & 0x1FF, 1);
}
static void memb_release(uint16_t k)
{
	key_event(k & 0x1FF, 0);
	if ((k & SFT) && --memb_shift_n == 0) {
		// keep the PC shift if CAPS SHIFT itself is held
		if (!((memb_prev >> K(0,0)) & 1)) key_event(0x12, 0);
	}
}

static void membrane_poll(void)
{
	uint64_t m = KEYB_LO | ((uint64_t)KEYB_HI << 32);
	int n = 0;
	for (uint64_t t = m; t; t &= t - 1) n++;
	if (n > 8) m = 0;                         // a misread matrix: never pass that on
	uint64_t ch = m ^ memb_prev;
	if (!ch) return;
	int extend = (m >> K(0,5)) & 1;
	memb_prev = m;
	for (int i = 0; i < 56; i++) {
		if (!((ch >> i) & 1) || i == K(0,5)) continue;
		int down = (m >> i) & 1;
		if (down) {
			uint16_t k = memb_map[i];
			if (extend) {
				k = 0;
				if (i == K(6,0)) { hotkey_menu = 1; memb_sent[i] = 0xFFFF; continue; }
				int digit = -1;
				if (i >= K(3,0) && i <= K(3,4)) digit = i - K(3,0);          // 1..5
				if (i >= K(4,0) && i <= K(4,4)) digit = 9 - (i - K(4,0));    // 0,9,8,7,6
				if (digit >= 0) k = memb_fkey[digit];
			}
			if (!k) { memb_sent[i] = 0xFFFF; continue; }
			memb_sent[i] = k;
			if (i == K(0,0)) { if (memb_shift_n == 0) key_event(0x12, 1); }   // CAPS SHIFT
			else memb_press(k);
		}
		else if (memb_sent[i] != 0xFFFF) {
			uint16_t k = memb_sent[i];
			memb_sent[i] = 0xFFFF;
			if (i == K(0,0)) { if (memb_shift_n == 0) key_event(0x12, 0); }
			else memb_release(k);
		}
	}
}

// ------------------------------------------------------------ buttons
static uint32_t btn_prev, reset_t0;

static void buttons_poll(void)
{
	uint32_t b = INPUTS & (BTN_DRIVE | BTN_NMI | BTN_RESET);
	uint32_t pressed = b & ~btn_prev;
	if (pressed & BTN_DRIVE) hotkey_menu = 1;
	if (pressed & BTN_NMI)   hotkey_reset = 1;
	if (pressed & BTN_RESET) reset_t0 = millis();
	if ((b & BTN_RESET) && millis() - reset_t0 > 2000) MISC = MISC_REBOOT_NEXT;   // back to NextZXOS
	if ((btn_prev & BTN_RESET) && !(b & BTN_RESET)) hotkey_reset = 1;
	btn_prev = b;
}

// ------------------------------------------------------------ public
void input_init(void)
{
	for (int i = 0; i < 56; i++) memb_sent[i] = 0xFFFF;
	memb_prev = 0;
	ps2_probe(0);
	ps2_probe(1);
}

void input_poll(void)
{
	uint32_t v;
	while ((v = PS2_KBD) & 0x100)   ps2_byte(0, (uint8_t)v);
	while ((v = PS2_MOUSE) & 0x100) ps2_byte(1, (uint8_t)v);
	membrane_poll();
	buttons_poll();
}

// the membrane's keys are released too (the menu opening hides them)
void input_menu_opened(void)
{
	input_release_all();
	for (int i = 0; i < 56; i++) memb_sent[i] = 0xFFFF;
	memb_shift_n = 0;
}
