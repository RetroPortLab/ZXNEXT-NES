// NESNext control firmware: does on the Next what MiST's ARM does for the
// NES core: sends the game files to the core, loads and saves the battery
// RAM, passes the keyboards on as pad 1, and runs the menu (the status word).
//
// The files live in /nes on either of the Next's SD cards; battery saves go
// in /nes/saves, the FDS BIOS is /nes/disksys.rom.
//
// GPL-2.0-or-later
#include "lib.h"
#include "hw.h"
#include "osd.h"
#include "icons.h"
#include "input.h"
#include "fatfs/ff.h"

#ifdef LITE
// NEXTNESLite: the KS2 build (make LITE=1): .nes games only, mappers as
// lite_mappers.h (tools/lite_mappers.py), PRG up to 1 MB and CHR up to
// 512 KB (the KS2's 2 MB), 480p, HDMI picture only, one SD card is enough
#define VERSION "NEXTNESLite 0.6"
#define GG_MAX 4             // Game Genie codes the KS2 build compares
#include "lite_mappers.h"
#else
#define VERSION "NEXTNES 0.8"
#define GG_MAX 8
#endif
#define MISC_RGB15 0x02   // MISC [1]: 15 kHz RGB on VGA
#define MACHINE "Nintendo NES"
#define HOME    "/nes"
#define SAVES   HOME "/saves"
#define FDS_BIOS HOME "/disksys.rom"
#define CHEATS  HOME "/cheats"
#define PALFILE HOME "/palette.pal"
#define PAD_MAP REG(0x29)   // 3 bits per NES button (A B Select Start): the pad button it takes; turbo A [15:12], B [19:16]
#define PAL_W   REG(0x2A)   // custom palette entry: [29:24] colour, [23:0] RGB
#define AUD_CFG REG(0x2B)   // [2:0] cartridge level (quarters) [7:4] HDMI volume [11:8] jack volume [12] jack off
#define GG_W0   REG(0x2C)   // Game Genie: {compare, data}
#define GG_W1   REG(0x2D)   //             {on, slot[30:28], compare on, address[14:0]}: commits
// VIDEO: [1:0] scanlines [3:2] aspect [4] soft edges [7:5] overscan [8] 15 kHz separate sync [14] 720p

// the status word (next/nesnext_core.v)
#define ST_RESET     (1u << 0)
#define ST_SYS_SH    1
#define ST_PAL_SH    3
#define ST_JSWAP     (1u << 8)
#define ST_MDPAD     (1u << 9)
#define ST_MENU      (1u << 10)
#define ST_FDS_EJECT (1u << 11)
#define ST_SIDE_SH   12
#define ST_MIRROR    (1u << 15)
#define ST_DVI       (1u << 18)
#define ST_PAUSE     (1u << 19)
#define ST_CHOFF_SH  20
#define ST_SPREAD_SH 25
#define ST_FILTER_SH 27
#define ST_GENIE     (1u << 29)

// core status
#define CS_GAME      (1u << 0)
#define CS_BAD       (1u << 1)
#define CS_LOADING   (1u << 2)
#define CS_SRAM      (1u << 3)
#define CS_SAVECNT_SH 8

static FATFS fs[2];
static int sd_mounted;
static int card_ok[2];
static int home_card;

// settings (/nes/nesnext.cfg)
static uint8_t sys_type;         // 0 NTSC, 1 PAL, 2 Dendy
static uint8_t palette;          // 0..14, 15 custom (/nes/palette.pal)
static uint8_t joyswap;
static uint8_t pads_hold;        // pads kept from the console: menu just closed, or Start + Z, until every button is up
static uint8_t mdpad = 1;
static uint8_t scanlines;
static uint8_t crop;             // overscan: 0 shown, 1 top + bottom, 2 left, 3 both, 4 all edges, 5 more
#ifdef LITE
static uint8_t hdmi_audio = 0;   // KS2: picture only
#else
static uint8_t hdmi_audio = 1;
#endif
static uint8_t cart_lv = 3;      // cartridge sound: index into lv_q
static uint8_t rgb15;            // VGA: 15 kHz RGB instead of 480p
static uint8_t sync_sep;         // 15 kHz: separate H and V sync
#ifdef LITE
static uint8_t hdmi720 = 0;      // KS2: 480p only
#else
static uint8_t hdmi720 = 1;      // (0.7: 720p on a new install) HDMI as 1280x720p 60 Hz instead of 720x480p (VGA then off; not with rgb15)
#endif
#ifdef LITE
static uint8_t hdmi576;          // 0.6: 60 Hz games at 576p 50 Hz too (the frame buffer), for screens that show 480p badly
#endif
static uint8_t aspect;           // 0 4:3, 1 8:7, 2 1:1, 3 (720p) 4 pixels a dot
static uint8_t soft;             // soft edges on uneven dots
static uint8_t chan_off;         // channels off: square 1, square 2, triangle, noise, DMC
static uint8_t spread;           // stereo: 0 off, 1 light, 2 wide
static uint8_t filter;           // 0 off, 1 NES, 2 Famicom
static uint8_t hdmi_vol = 8, jack_vol = 8, jack_on = 1;
static uint8_t pause_menu = 1;   // the game held still while the menu is open
static uint8_t mirror;           // invert mirroring (taken at a game's load)
static uint8_t genie = 1;        // Game Genie codes on (when the game has any)
static uint8_t turbo[2] = { 5, 6 };   // turbo A / B: 0 off, else the pad button + 1 (default Y, Z)

static const uint8_t lv_q[6] = { 0, 2, 3, 4, 5, 6 };
static const char *const lv_names[6] = { "off", "50%", "75%", "100%", "125%", "150%" };
static const char *const vol_names[9] = { "0%", "6%", "13%", "20%", "31%", "45%", "63%", "81%", "100%" };
static const char *const crop_names[6] = { "shown", "top + bottom", "left edge", "top/bottom + left", "all edges", "more (16 lines)" };
static const char *const aspect_names[4] = { "4:3", "8:7 pixels", "1:1 square", "4 pixels a dot" };
static const char *const spread_names[3] = { "off (mono)", "light", "wide" };
static const char *const filter_names[3] = { "off", "NES", "Famicom" };
static const char *const chan_names[5] = { "Square 1", "Square 2", "Triangle", "Noise", "DMC (samples)" };

// The pad button each NES button takes (A B Select Start; NESNext 0.4, as
// SNESNext 0.17 / 0.20): 0 B (fire 1), 1 C (fire 2), 2 A, 3 X, 4 Y, 5 Z,
// 6 Start, 7 Mode.  The default is 0.3's layout.
static const uint8_t btn_default[4] = { 0, 1, 2, 6 };
static uint8_t btn_src[4] = { 0, 1, 2, 6 };
static const char *const nes_btn_names[4] = { "NES A", "NES B", "NES Select", "NES Start" };
static const char *const pad_btn_names[8] = { "B / fire 1", "C / fire 2", "A", "X", "Y", "Z", "Start", "Mode" };
static void pad_map_write(void)
{
	uint32_t m = 0;
	for (int i = 0; i < 4; i++) m |= (uint32_t)(btn_src[i] & 7) << (3 * i);
	if (turbo[0]) m |= ((uint32_t)(turbo[0] - 1) << 12) | (1u << 15);
	if (turbo[1]) m |= ((uint32_t)(turbo[1] - 1) << 16) | (1u << 19);
	PAD_MAP = m;
}
static void audio_write(void)
{
	AUD_CFG = lv_q[cart_lv] | ((uint32_t)hdmi_vol << 4) | ((uint32_t)jack_vol << 8) | (jack_on ? 0 : (1u << 12));
}
static char game_path[PATH_LEN];

// the game in
static uint8_t is_fds;
static uint8_t fds_side;         // 0 auto, 1-4: side 1A, 1B, 2A, 2B
static uint8_t fds_sides;
static uint32_t save_size;       // battery RAM (0: none)
static char save_file[PATH_LEN];
static uint8_t gg_count;         // the game's Game Genie codes (0-8)
static uint8_t pal_ok;           // /nes/palette.pal loaded

static const char *const sys_names[3] = { "NTSC", "PAL", "Dendy" };
static const char *const scan_names[4] = { "off", "light (25%)", "medium (50%)", "dark (75%)" };
static const char *const pal_names[16] = {
	"Digital Prime", "Smooth (FBX)", "Unsaturated V6", "FCEUX", "NES Classic", "Composite Direct",
	"PC-10", "PVM", "Wavebeam", "Reality C", "Sony CXA", "YUV (Nestopia)", "Greyscale", "Rockman 9",
	"Nintendulator", "Custom" };
static const char *const side_names[5] = { "auto", "1A", "1B", "2A", "2B" };

static const char *ext_of(const char *p) { const char *e = strrchr(p, '.'); const char *s = strrchr(p, '/'); return (e && (!s || e > s)) ? e : ""; }
static const char *basename_(const char *p) { const char *s = strrchr(p, '/'); return s ? s + 1 : p; }
static int atoi_(const char *v) { int n = 0; while (*v >= '0' && *v <= '9') n = n * 10 + *v++ - '0'; return n; }
static int hexv(char c) { return (c >= '0' && c <= '9') ? c - '0' : (c >= 'a' && c <= 'f') ? c - 'a' + 10 : (c >= 'A' && c <= 'F') ? c - 'A' + 10 : -1; }

static void put_line(FIL *f, const char *k, const char *v)
{
	UINT n; char line[PATH_LEN + 24];
	snprintf_(line, sizeof(line), "%s=%s\n", k, v);
	f_write(f, line, strlen(line), &n);
}
static void put_num(FIL *f, const char *k, unsigned v) { char b[12]; snprintf_(b, sizeof(b), "%u", v); put_line(f, k, b); }

static void cfg_save(void)
{
	FIL f;
	f_mkdir(HOME);
	if (f_open(&f, HOME "/nesnext.cfg", FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) return;
	char b[24];
	put_num(&f, "system", sys_type);
	put_num(&f, "palette", palette);
	b[0] = '0' + btn_src[0]; b[1] = '0' + btn_src[1]; b[2] = '0' + btn_src[2]; b[3] = '0' + btn_src[3]; b[4] = 0;
	put_line(&f, "buttons", b);         // the pad button for NES A, B, Select, Start
	snprintf_(b, sizeof(b), "%u%u", turbo[0], turbo[1]);
	put_line(&f, "turbo", b);           // turbo A, B: 0 off, else the pad button + 1
	snprintf_(b, sizeof(b), "%03x,%03x,%03x,%03x", kbd_keys[0], kbd_keys[1], kbd_keys[2], kbd_keys[3]);
	put_line(&f, "keys", b);            // the keys for A, B, Select, Start (PS/2 codes)
	put_num(&f, "joyswap", joyswap);
	put_num(&f, "mdpads", mdpad);
	put_num(&f, "scanlines", scanlines);
	put_num(&f, "crop", crop);
	put_num(&f, "hdmi_audio", hdmi_audio);
	put_num(&f, "cart_level", cart_lv);
	put_num(&f, "rgb15", rgb15);
	put_num(&f, "sync_sep", sync_sep);
	put_num(&f, "hdmi720", hdmi720);
#ifdef LITE
	put_num(&f, "hdmi576", hdmi576);
#endif
	put_num(&f, "aspect", aspect);
	put_num(&f, "soft", soft);
	put_num(&f, "channels_off", chan_off);
	put_num(&f, "stereo", spread);
	put_num(&f, "filter", filter);
	put_num(&f, "hdmi_volume", hdmi_vol);
	put_num(&f, "jack_volume", jack_vol);
	put_num(&f, "jack", jack_on);
	put_num(&f, "pause_menu", pause_menu);
	put_num(&f, "mirror", mirror);
	put_num(&f, "genie", genie);
	put_line(&f, "game", game_path);
	f_close(&f);
}

static void cfg_load(void)
{
	FIL f; UINT n;
	if (f_open(&f, HOME "/nesnext.cfg", FA_READ) != FR_OK) return;
	char *data = (char *)scratch;
	f_read(&f, data, sizeof(scratch) - 1, &n);
	data[n] = 0;
	f_close(&f);
	int have_btns = 0, have_crop = 0, have_aspect = 0, have_lv = 0;
	int old_ovs = 0, old_a43 = 1, old_exp = 1;
	for (char *l = data; *l; ) {
		char *e = strchr(l, '\n'); if (e) *e = 0;
		char *r = strchr(l, '\r'); if (r) *r = 0;
		char *v = strchr(l, '=');
		if (v) {
			*v++ = 0;
			int x = atoi_(v);
			if (!strcmp(l, "system")) sys_type = x > 2 ? 0 : x;
			else if (!strcmp(l, "palette")) palette = x > 15 ? 0 : x;
			else if (!strcmp(l, "swap_ab")) { if (x && !have_btns) { btn_src[0] = 1; btn_src[1] = 0; } }   // (0.3's A/B swap)
			else if (!strcmp(l, "buttons") && strlen(v) == 4) {
				for (int i = 0; i < 4; i++) btn_src[i] = (v[i] - '0') & 7;
				have_btns = 1;
			}
			else if (!strcmp(l, "turbo") && strlen(v) == 2) {
				for (int i = 0; i < 2; i++) { turbo[i] = v[i] - '0'; if (turbo[i] > 8) turbo[i] = 0; }
			}
			else if (!strcmp(l, "keys") && strlen(v) == 15) {
				for (int i = 0; i < 4; i++) {
					int a = hexv(v[i * 4]), b = hexv(v[i * 4 + 1]), c = hexv(v[i * 4 + 2]);
					if (a >= 0 && b >= 0 && c >= 0) kbd_keys[i] = (a << 8) | (b << 4) | c;
				}
			}
			else if (!strcmp(l, "hdmi720")) hdmi720 = x != 0;
#ifdef LITE
			else if (!strcmp(l, "hdmi576")) hdmi576 = x != 0;
#endif
			else if (!strcmp(l, "aspect")) { aspect = x & 3; have_aspect = 1; }
			else if (!strcmp(l, "aspect43")) old_a43 = x != 0;          // (0.4, 0.5)
			else if (!strcmp(l, "soft")) soft = x != 0;
			else if (!strcmp(l, "joyswap")) joyswap = x != 0;
			else if (!strcmp(l, "mdpads")) mdpad = x != 0;
			else if (!strcmp(l, "scanlines")) scanlines = x & 3;
			else if (!strcmp(l, "crop")) { crop = x > 5 ? 0 : x; have_crop = 1; }
			else if (!strcmp(l, "overscan")) old_ovs = x != 0;           // (0.5 and before)
			else if (!strcmp(l, "hdmi_audio")) hdmi_audio = x != 0;
			else if (!strcmp(l, "cart_level")) { cart_lv = x > 5 ? 3 : x; have_lv = 1; }
			else if (!strcmp(l, "exp_audio")) old_exp = x != 0;          // (0.5 and before)
			else if (!strcmp(l, "rgb15")) rgb15 = x != 0;
			else if (!strcmp(l, "sync_sep")) sync_sep = x != 0;
			else if (!strcmp(l, "channels_off")) chan_off = x & 31;
			else if (!strcmp(l, "stereo")) spread = x > 2 ? 0 : x;
			else if (!strcmp(l, "filter")) filter = x > 2 ? 0 : x;
			else if (!strcmp(l, "hdmi_volume")) hdmi_vol = x > 8 ? 8 : x;
			else if (!strcmp(l, "jack_volume")) jack_vol = x > 8 ? 8 : x;
			else if (!strcmp(l, "jack")) jack_on = x != 0;
			else if (!strcmp(l, "pause_menu")) pause_menu = x != 0;
			else if (!strcmp(l, "mirror")) mirror = x != 0;
			else if (!strcmp(l, "genie")) genie = x != 0;
			else if (!strcmp(l, "game")) strlcpy_(game_path, v, sizeof(game_path));
		}
		if (!e) break;
		l = e + 1;
	}
	if (!have_crop) crop = old_ovs ? 3 : 0;
	if (!have_aspect) aspect = old_a43 ? 0 : 3;
	if (!have_lv) cart_lv = old_exp ? 3 : 0;
#ifdef LITE
	hdmi720 = 0; hdmi_audio = 0; soft = 0;   // (not in the KS2 build)
#endif
	if (rgb15) hdmi720 = 0;          // (15 kHz RGB runs from the 480p clocks)
	if (!hdmi720 && aspect == 3) aspect = 0;
}

// ------------------------------------------------------------ the status word
static uint32_t pulses;          // bits held for a moment, then let go
static uint32_t pulse_t;
static int hold_reset;           // while a game and its save go in

static uint32_t status_word(void)
{
	uint32_t s = pulses;
	if (hold_reset)  s |= ST_RESET;
	s |= (uint32_t)sys_type << ST_SYS_SH;
	s |= (uint32_t)palette << ST_PAL_SH;          // (15: the custom one, in video_nes.v)
	if (joyswap)     s |= ST_JSWAP;
	if (mdpad)       s |= ST_MDPAD;
	if (osd_visible() || pads_hold) s |= ST_MENU;
	s |= (uint32_t)fds_side << ST_SIDE_SH;
	if (mirror)      s |= ST_MIRROR;
	if (!hdmi_audio) s |= ST_DVI;
	if (pause_menu && osd_visible() && !hold_reset && (CORE_ST & CS_GAME)) s |= ST_PAUSE;
	s |= (uint32_t)chan_off << ST_CHOFF_SH;
	s |= (uint32_t)spread << ST_SPREAD_SH;
	s |= (uint32_t)filter << ST_FILTER_SH;
	if (genie && gg_count) s |= ST_GENIE;
	return s;
}

static void status_write(void) { STATUS = status_word(); }

static void pulse(uint32_t bit)
{
	pulses |= bit;
	status_write();
	pulse_t = millis();
}

static void pulse_poll(void)
{
	if (pulses && millis() - pulse_t > 40) { pulses = 0; status_write(); }
}

static void set_video(void)
{
	VIDEO = (scanlines & 3) | ((uint32_t)aspect << 2) | (soft ? 0x10 : 0) | ((uint32_t)crop << 5) |
	        (sync_sep ? 0x100 : 0) | (hdmi720 ? 0x4000 : 0);
#ifdef LITE
	if (hdmi576) VIDEO |= 0x200;      // [9]: 60 Hz games at 576p (next/video_nes.v)
#endif
	MISC  = (hdmi_audio ? 0 : MISC_DVI) | (rgb15 ? MISC_RGB15 : 0);
}

// ------------------------------------------------------------ custom palette
// /nes/palette.pal: 64 colours of 3 bytes (a 512-colour file with the
// emphasis colours too: its first 64 are taken)
static void pal_load(void)
{
	FIL f; UINT n;
	pal_ok = 0;
	if (f_open(&f, PALFILE, FA_READ) != FR_OK) return;
	if (f_read(&f, scratch, 192, &n) == FR_OK && n == 192) {
		for (int i = 0; i < 64; i++) {
			PAL_W = ((uint32_t)i << 24) | ((uint32_t)scratch[i * 3] << 16) | ((uint32_t)scratch[i * 3 + 1] << 8) | scratch[i * 3 + 2];
			for (volatile int k = 0; k < 8; k++) ;     // (the picture's clock takes each in turn)
		}
		pal_ok = 1;
	}
	f_close(&f);
}

// ------------------------------------------------------------ Game Genie
// /nes/cheats/<game>.txt: Game Genie codes, 6 or 8 letters, one a line
// (anything after the code is ignored; # starts a comment), up to 8.
static int gg_letter(char c)
{
	static const char L[] = "APZLGITYEOXUKSVN";
	if (c >= 'a' && c <= 'z') c -= 32;
	for (int i = 0; i < 16; i++) if (L[i] == c) return i;
	return -1;
}

static void gg_load(const char *game)
{
	FIL f; UINT n;
	char path[PATH_LEN];
	char name[PATH_LEN];
	strlcpy_(name, basename_(game), sizeof(name));
	char *dot = strrchr(name, '.'); if (dot) *dot = 0;
	snprintf_(path, sizeof(path), CHEATS "/%s.txt", name);
	gg_count = 0;
	if (f_open(&f, path, FA_READ) == FR_OK) {
		char *d = (char *)scratch;
		if (f_read(&f, d, sizeof(scratch) - 1, &n) != FR_OK) n = 0;
		d[n] = 0;
		f_close(&f);
		for (char *l = d; *l && gg_count < GG_MAX; ) {
			char *e = strchr(l, '\n'); if (e) *e = 0;
			while (*l == ' ' || *l == '\t') l++;
			int k[8], len = 0;
			while (len < 8 && gg_letter(l[len]) >= 0) { k[len] = gg_letter(l[len]); len++; }
			int ok = (len == 6 || len == 8) && gg_letter(l[len]) < 0 && *l != '#';
			if (ok) {
				uint32_t addr = 0x8000 | ((k[3] & 7) << 12) | ((k[5] & 7) << 8) | ((k[4] & 8) << 8) |
				                ((k[2] & 7) << 4) | ((k[1] & 8) << 4) | (k[4] & 7) | (k[3] & 8);
				uint32_t data, cmp = 0;
				if (len == 6) data = ((k[1] & 7) << 4) | ((k[0] & 8) << 4) | (k[0] & 7) | (k[5] & 8);
				else {
					data = ((k[1] & 7) << 4) | ((k[0] & 8) << 4) | (k[0] & 7) | (k[7] & 8);
					cmp  = ((k[7] & 7) << 4) | ((k[6] & 8) << 4) | (k[6] & 7) | (k[5] & 8);
				}
				GG_W0 = (cmp << 8) | data;
				GG_W1 = (1u << 31) | ((uint32_t)gg_count << 28) | (len == 8 ? (1u << 27) : 0) | (addr & 0x7FFF);
				printf_("genie: %04X = %02X (compare %02X)\n", (unsigned)addr, (unsigned)data, (unsigned)cmp);
				gg_count++;
			}
			if (!e) break;
			l = e + 1;
		}
	}
	for (int i = gg_count; i < 8; i++) { GG_W0 = 0; GG_W1 = (uint32_t)i << 28; }
}

// ------------------------------------------------------------ files to the core
static char status_msg[34];


static void loading_kb(uint32_t bytes)
{
	if (!osd_visible()) return;
	snprintf_(status_msg, sizeof(status_msg), "Loading %u KB", (unsigned)(bytes >> 10));
	osd_print(15, status_msg, 0); osd_update();
	status_msg[0] = 0;
}

// a file as a download: index 0 .nes, 1 the FDS BIOS, 2 .fds, 3 .nsf
static int send_file(const char *path, uint8_t index, uint32_t max)
{
	FIL f; UINT n;
	if (f_open(&f, path, FA_READ) != FR_OK) return 0;
	uint32_t size = f_size(&f);
	if (size > max || size < 16) { f_close(&f); return -1; }
	printf_("load: %s (%u bytes) as index %u\n", path, (unsigned)size, index);
	IO_CTRL = 0x100 | index;
	delay_ms(1);                      // the loader leaves its reset
	uint32_t a = 0;
	while (a < size) {
		if (f_read(&f, scratch, sizeof(scratch), &n) != FR_OK || !n) break;
		for (UINT i = 0; i < n; i++) IO_DATA = scratch[i];
		a += n;
		if (!(a & 0xFFFF)) loading_kb(a);
	}
	IO_CTRL = index;
	f_close(&f);
	return a >= size;
}

// the loader is done (the header was looked at, the data written)
static int wait_loaded(void)
{
	uint32_t t = millis();
	delay_ms(2);
	while ((CORE_ST & CS_LOADING) && millis() - t < 2000) ;
	return !(CORE_ST & CS_BAD);
}

// ------------------------------------------------------------ battery RAM
static void sv_write(uint32_t a, uint8_t v) { SAVE_IO = 0x80000000u | ((uint32_t)v << 18) | (a & 0x3FFFF); }
static uint8_t sv_read(uint32_t a) { SAVE_IO = a & 0x3FFFF; return SAVE_IO; }

#ifdef SIM
#define SAVE_QUIET_MS 100
#define SAVE_MAX_MS   150
#else
#define SAVE_QUIET_MS 3000
#define SAVE_MAX_MS   30000
#endif
static uint32_t save_seen;       // the core's write count when last saved
static uint32_t save_change_t;   // the last write seen
static uint32_t save_first_t;    // the first write since the last save
static int save_dirty;

// the battery RAM into the core: the .sav file, or zeros
static void save_load(void)
{
	FIL f; UINT n;
	uint32_t a = 0;
	if (save_size && f_open(&f, save_file, FA_READ) == FR_OK) {
		while (a < save_size) {
			if (f_read(&f, scratch, sizeof(scratch), &n) != FR_OK || !n) break;
			for (UINT i = 0; i < n && a < save_size; i++) sv_write(a++, scratch[i]);
		}
		f_close(&f);
		printf_("save: %s, %u bytes in\n", save_file, (unsigned)a);
	}
	for (; a < save_size; a++) sv_write(a, 0);
	save_seen = (CORE_ST >> CS_SAVECNT_SH) & 0xFF;
	save_dirty = 0;
}

static int save_now(void)
{
	FIL f; UINT n;
	if (!save_size) return 0;
	f_mkdir(SAVES);
	if (f_open(&f, save_file, FA_WRITE | FA_CREATE_ALWAYS) != FR_OK) return 0;
	for (uint32_t a = 0; a < save_size; ) {
		UINT k = 0;
		while (k < sizeof(scratch) && a < save_size) scratch[k++] = sv_read(a++);
		f_write(&f, scratch, k, &n);
	}
	f_close(&f);
	save_dirty = 0;
	printf_("save: %s written\n", save_file);
	return 1;
}

// to the card once it has been quiet for 3 s, or 30 s after the first
// change for games that write their battery RAM all the time
static void save_poll(void)
{
	if (!save_size) return;
	uint32_t c = (CORE_ST >> CS_SAVECNT_SH) & 0xFF, now = millis();
	if (c != save_seen) {
		if (!save_dirty) save_first_t = now;
		save_seen = c; save_dirty = 1; save_change_t = now;
	}
	if (save_dirty && (now - save_change_t > SAVE_QUIET_MS || now - save_first_t > SAVE_MAX_MS)) save_now();
}

// ------------------------------------------------------------ a game
static int load_game(const char *path)
{
	const char *e = ext_of(path);
	int fds = !strcasecmp(e, ".fds"), nsf = !strcasecmp(e, ".nsf");
	uint8_t hdr[16];
	FIL f; UINT n;

	if (save_dirty) save_now();
	if (f_open(&f, path, FA_READ) != FR_OK) { strlcpy_(status_msg, "Can't open it", sizeof(status_msg)); return 0; }
	if (f_read(&f, hdr, 16, &n) != FR_OK || n != 16) n = 0;
	f_close(&f);
	if (n != 16) { strlcpy_(status_msg, "Too short for a game", sizeof(status_msg)); return 0; }
#ifdef LITE
	if (fds || nsf) { strlcpy_(status_msg, "Not on the KS2: .nes only", sizeof(status_msg)); return 0; }
	if (!memcmp(hdr, "NES\x1a", 4)) {
		int nes2 = (hdr[7] & 0x0C) == 0x08;
		unsigned mapper = (hdr[6] >> 4) | (hdr[7] & 0xF0) | (nes2 ? (hdr[8] & 0x0F) << 8 : 0);
		uint32_t prg = (uint32_t)(hdr[4] | (nes2 ? (hdr[9] & 0x0F) << 8 : 0)) << 14;
		uint32_t chr = (uint32_t)(hdr[5] | (nes2 ? (hdr[9] & 0xF0) << 4 : 0)) << 13;
		if (mapper > 255 || !((lite_mappers[mapper >> 5] >> (mapper & 31)) & 1)) {
			snprintf_(status_msg, sizeof(status_msg), "Mapper %u: not on the KS2", mapper);
			return 0;
		}
		if (prg > 0x100000 || chr > 0x80000) { strlcpy_(status_msg, "Too big for the KS2", sizeof(status_msg)); return 0; }
	}
#endif
	if (fds) {
		FILINFO fi;
		if (f_stat(FDS_BIOS, &fi) != FR_OK) { strlcpy_(status_msg, "No " FDS_BIOS, sizeof(status_msg)); return 0; }
	}

	hold_reset = 1; status_write();
	int ok;
	if (fds) {
		ok = send_file(FDS_BIOS, 1, 0x2000) > 0 && wait_loaded();
		delay_ms(5);
		ok = ok && send_file(path, 2, 0x100000) > 0;
		// sides: 65500 bytes each, after a 16-byte header if there is one
		FILINFO fi; f_stat(path, &fi);
		uint32_t body = fi.fsize - (memcmp(hdr, "FDS\x1a", 4) ? 0 : 16);
		fds_sides = body / 65500; if (fds_sides < 1) fds_sides = 1; if (fds_sides > 4) fds_sides = 4;
	}
#ifdef LITE
	else ok = send_file(path, 0, 0x180000 + 528) > 0;   // 1.5 MB, a header and a trainer
#else
	else ok = send_file(path, nsf ? 3 : 0, 0x300000) > 0;
#endif
	ok = ok && wait_loaded();
	if (!ok) {
		hold_reset = 0; status_write();
		strlcpy_(status_msg, "Not a game I can run", sizeof(status_msg));
		return 0;
	}

	// battery RAM: iNES byte 6 bit 1; NES 2.0 says how much (64 << n), else 8 KB
	is_fds = fds;
	save_size = 0;
	if (!fds && !nsf && !memcmp(hdr, "NES\x1a", 4) && (hdr[6] & 2)) {
		save_size = 8192;
		if ((hdr[7] & 0x0C) == 0x08 && (hdr[10] >> 4)) save_size = 64u << (hdr[10] >> 4);
		if (save_size > 0x20000) save_size = 0x20000;
		char name[PATH_LEN];
		strlcpy_(name, basename_(path), sizeof(name));
		char *dot = strrchr(name, '.'); if (dot) *dot = 0;
		snprintf_(save_file, sizeof(save_file), SAVES "/%s.sav", name);
	}
	gg_load(path);                    // (the NES still held in reset)
	save_load();
	hold_reset = 0;
	fds_side = 0;
	status_write();
	strlcpy_(game_path, path, sizeof(game_path));
	cfg_save();
	return 1;
}

static void nes_reset(void) { pulse(ST_RESET); }

// ------------------------------------------------------------ the file list
// NESNext 0.4 (SNESNext 0.24): the list holds only the 13 entries on the
// screen, in the scratch buffer, and reads the folder through once each
// time the window moves, picking the entries next after (or before) a given
// one in the list's order: so a folder can hold any number of games.
// (Until 0.3 every name was kept in 3.5 KB, 200 at most.)
// An entry is a class (0 the parent folder / the other card, 1 a folder, 2 a
// game) and its name; the order is by class, then name without case.  The
// battery saves and settings writers keep off the scratch buffer while the
// list is open (list_busy).
#define WIN  13
#define SLOT 130                          // class, a name of up to FF_MAX_LFN, 0
#define SLOTP(i) ((char *)scratch + (i) * SLOT)
#define WKEY  SLOTP(WIN)                  // the entry the window is taken after / before
#define WCAND SLOTP(WIN + 1)              // the entry being looked at
#define FNAME(n) (SLOTP((n) - menu_top) + 1)
#define ISDIR(n) (SLOTP((n) - menu_top)[0] < 2)
_Static_assert((WIN + 2) * SLOT <= sizeof(scratch), "the file list's window doesn't fit the scratch buffer");
static int menu_mode, menu_sel, menu_top, menu_back_sel;
static int file_count, wn, wrank;         // entries in the folder, in the window, before the window (forward)
static uint8_t wmode, wkeyed;             // 0 after the key, 1 from the key on, 2 before the key
static char cur_dir[128] = HOME;

static char *mk_entry(char *e, int cls, const char *name) { e[0] = cls; strlcpy_(e + 1, name, SLOT - 1); return e; }
static int ecmp(const char *a, const char *b) { return a[0] != b[0] ? a[0] - b[0] : strcasecmp(a + 1, b + 1); }

static void win_add(int cls, const char *name)
{
	char *c = mk_entry(WCAND, cls, name);
	int i;
	file_count++;
	if (wkeyed) {
		int d = ecmp(c, WKEY);
		if (wmode == 2 ? d >= 0 : wmode ? d < 0 : d <= 0) { if (wmode != 2) wrank++; return; }
	}
	if (wmode != 2) {                     // the WIN smallest: the last one drops out
		for (i = wn; i > 0 && ecmp(c, SLOTP(i - 1)) < 0; i--) ;
		if (i >= WIN) return;
		if (wn < WIN) wn++;
		memmove(SLOTP(i + 1), SLOTP(i), (wn - 1 - i) * SLOT);
	}
	else {                                // the WIN largest: the first one drops out
		for (i = 0; i < wn && ecmp(c, SLOTP(i)) > 0; i++) ;
		if (wn < WIN) { memmove(SLOTP(i + 1), SLOTP(i), (wn - i) * SLOT); wn++; }
		else { if (!i) return; i--; memmove(SLOTP(0), SLOTP(1), i * SLOT); }
	}
	memcpy(SLOTP(i), c, SLOT);
}

static int at_root(const char *p)
{
	if (p[0] && p[1] == ':') p += 2;
	return !p[0] || !strcmp(p, "/");
}
static int is_card_name(const char *n) { return (n[0] == '0' || n[0] == '1') && n[1] == ':' && !n[2]; }

static int wanted(const char *name)
{
	const char *e = ext_of(name);
#ifdef LITE
	return !strcasecmp(e, ".nes");
#else
	return !strcasecmp(e, ".nes") || !strcasecmp(e, ".fds") || !strcasecmp(e, ".nsf");
#endif
}

// read the folder: the window becomes the entries after / from / before key
// (any entry, or one made in WKEY); without a key, the folder's first
static void win_load(const char *key, int mode)
{
	DIR d; FILINFO fi;
	wkeyed = key != 0; wmode = mode;
	if (key) memmove(WKEY, key, SLOT);
	file_count = wn = wrank = 0;
	if (!at_root(cur_dir)) win_add(0, "..");
	else if (card_ok[0] && card_ok[1]) {
		// at the top of a card: the other card is a folder too
		int here = (cur_dir[0] && cur_dir[1] == ':') ? cur_dir[0] - '0' : home_card;
		win_add(0, here ? "0:" : "1:");
	}
	if (f_opendir(&d, cur_dir[0] ? cur_dir : "/") != FR_OK) return;
	int in_home = !strcasecmp(basename_(cur_dir), "nes");
	while (f_readdir(&d, &fi) == FR_OK && fi.fname[0]) {
		if (fi.fattrib & (AM_HID | AM_SYS)) continue;
		int dir = (fi.fattrib & AM_DIR) != 0;
		if (dir && in_home && (!strcasecmp(fi.fname, "saves") || !strcasecmp(fi.fname, "cheats"))) continue;
		if (!dir && !wanted(fi.fname)) continue;
		win_add(dir ? 1 : 2, fi.fname);
	}
	f_closedir(&d);
}

// the window from the folder's first entry, or from the game called name on
static void win_start(const char *name)
{
	if (name) {
		win_load(mk_entry(WKEY, 2, name), 1);
		menu_top = wrank;
		if (wn) { menu_sel = menu_top; return; }
	}
	win_load(0, 0);
	menu_sel = menu_top = 0;
}

// ------------------------------------------------------------ menu
enum { M_MAIN, M_CONTROLS, M_KEYS, M_VIDEO, M_SOUND, M_FILES };
#ifdef LITE
// (the KS2 build's pages leave out what it hasn't got: those items are
// numbered past the end, so they are never drawn or chosen)
enum { MI_GAME, MI_SAVE, MI_RESET, MI_COLD, MI_MIRROR, MI_GENIE, MI_PAUSE,
       MI_CONTROLS, MI_VIDEO, MI_SOUND, MI_EXIT, MAIN_ITEMS, MI_SIDE = 100, MI_EJECT };
#else
enum { MI_GAME, MI_SIDE, MI_EJECT, MI_SAVE, MI_RESET, MI_COLD, MI_MIRROR, MI_GENIE, MI_PAUSE,
       MI_CONTROLS, MI_VIDEO, MI_SOUND, MI_EXIT, MAIN_ITEMS };
#endif
enum { MC_MDPAD, MC_PORT, MC_BTN0, MC_TURBO = MC_BTN0 + 4, MC_DEFAULT = MC_TURBO + 2, MC_KEYS, MC_BACK, CONTROLS_ITEMS };
enum { KB_KEY0, KB_DEFAULT = KB_KEY0 + 4, KB_BACK, KEYS_ITEMS };
#ifdef LITE
enum { MV_SYS, MV_PAL, MV_SCAN, MV_CROP, MV_HDMIV, MV_ASPECT, MV_VGA, MV_SYNC, MV_BACK, VIDEO_ITEMS, MV_EDGE = 100 };
enum { MS_CH0, MS_CART = MS_CH0 + 5, MS_SPREAD, MS_FILTER, MS_JVOL, MS_JACK, MS_BACK, SOUND_ITEMS, MS_HDMI = 100, MS_HVOL };
#else
enum { MV_SYS, MV_PAL, MV_SCAN, MV_CROP, MV_HDMIV, MV_ASPECT, MV_EDGE, MV_VGA, MV_SYNC, MV_BACK, VIDEO_ITEMS };
enum { MS_CH0, MS_CART = MS_CH0 + 5, MS_SPREAD, MS_FILTER, MS_HDMI, MS_HVOL, MS_JVOL, MS_JACK, MS_BACK, SOUND_ITEMS };
#endif
static int list_busy(void) { return osd_visible() && menu_mode == M_FILES; }
// Controls page, Enter on a NES button: the next pad button pressed becomes
// its button.  1 waiting for every button up (the fire that chose the line),
// 2 listening, 3 waiting for that button up again.  cap_turbo: for turbo
// A / B's line instead.
static uint8_t cap_state, cap_turbo;
// Keyboard page, Enter on a line: the next key pressed (input.c)
static int8_t kcap = -1;

// ------------------------------------------------------------ scrolling names
// A name too long for its place on the selected line scrolls: a pause, then a
// column every 180 ms to the end, a pause, and back to the start.
static const char *sc_text;
static int sc_line = -1, sc_col, sc_width, sc_len, sc_off;
static uint32_t sc_t;

static void scroll_set(int line, int col, int width, const char *s)
{
	int n = strlen(s);
	if (n <= width || width < 4) return;
	sc_line = line; sc_col = col; sc_width = width; sc_text = s; sc_len = n; sc_off = 0;
	sc_t = millis() + 1000;
}

static void menu_tick(void)
{
	if (sc_line < 0 || !sc_text || (int32_t)(millis() - sc_t) < 0) return;
	int max = sc_len - sc_width;
	if (sc_off >= max) { sc_off = 0; sc_t = millis() + 1000; }
	else { sc_off++; sc_t = millis() + (sc_off >= max ? 1200 : 180); }
	osd_field(sc_line, sc_col, sc_width, sc_text + sc_off);
	osd_update();
}

// a menu line whose value is a file name: it scrolls when selected
static void item_name(int l, const char *icon, const char *label, const char *value, int sel)
{
	int lc = strlen(label);
	osd_item(l, icon, label, value, sel, 0);
	if (sel) scroll_set(l, 4 + lc, 27 - lc, value);
}

static void draw_title(const char *page)
{
	char line[40];
	snprintf_(line, sizeof(line), " %s", page ? page : VERSION);
	int n = strlen(line);
	while (n < OSD_COLS - 13) line[n++] = ' ';
	strlcpy_(line + n, MACHINE, sizeof(line) - n);
	osd_print(0, line, 0);
	osd_style(0, ST_TITLE);
}

static void draw_footer(const char *text, int warn)
{
	char line[40];
	snprintf_(line, sizeof(line), " %s", text);
	osd_print(15, line, 0);
	osd_style(15, warn ? ST_WARN : ST_FOOT);
}

static const char *name_or(const char *p, const char *none) { return p[0] ? basename_(p) : none; }

static int items(void)
{
	return menu_mode == M_MAIN ? MAIN_ITEMS : menu_mode == M_CONTROLS ? CONTROLS_ITEMS : menu_mode == M_KEYS ? KEYS_ITEMS :
	       menu_mode == M_VIDEO ? VIDEO_ITEMS : SOUND_ITEMS;
}
// lines shown greyed and stepped over
static int item_off(int i)
{
#ifdef LITE
	if (menu_mode == M_VIDEO) return (i == MV_SYNC && !rgb15) || (i == MV_HDMIV && rgb15);   // (15 kHz RGB: HDMI stays 480p)
#else
	if (menu_mode == M_VIDEO) return (i == MV_SYNC && !rgb15) || (i == MV_EDGE && hdmi720 && aspect >= 2);
#endif
	if (menu_mode == M_MAIN) return (i == MI_SIDE || i == MI_EJECT) && !is_fds;
	return 0;
}
static const char *onoff(int v) { return v ? "on" : "off"; }

static void draw_menu(void)
{
	uint32_t st = CORE_ST;
	char v[32];
	osd_clear();
	sc_line = -1; sc_text = 0;
	if (menu_mode == M_MAIN) {
		draw_title(0);
		for (int i = 0; i < MAIN_ITEMS; i++) {
			int sel = i == menu_sel, l = 1 + i;
			switch (i) {
			case MI_GAME:     item_name(l, IC_FILE, "Game", (st & CS_GAME) ? name_or(game_path, "none") : "none", sel); break;
			case MI_SIDE:     osd_item(l, IC_FLOPPY, "FDS disk side", is_fds ? side_names[fds_side] : "(FDS games)", sel, is_fds); break;
			case MI_EJECT:    osd_item(l, IC_EJECT, "FDS eject / next side", 0, sel, 0); break;
			case MI_SAVE:     if (save_size) snprintf_(v, sizeof(v), "%s", save_dirty ? "changed" : "saved");
			                  osd_item(l, IC_FILE, "Save game now", save_size ? v : "(battery games)", sel, 0); break;
			case MI_RESET:    osd_item(l, IC_RESET, "Reset", 0, sel, 0); break;
			case MI_COLD:     osd_item(l, IC_RESET, "Cold reset (reload)", 0, sel, 0); break;
			case MI_MIRROR:   osd_item(l, IC_MACHINE, "Invert mirroring", onoff(mirror), sel, 1); break;
			case MI_GENIE:    if (!gg_count) snprintf_(v, sizeof(v), "no codes");
			                  else snprintf_(v, sizeof(v), "%s (%u code%s)", onoff(genie), gg_count, gg_count > 1 ? "s" : "");
			                  osd_item(l, IC_FILE, "Game Genie", v, sel, gg_count != 0); break;
			case MI_PAUSE:    osd_item(l, IC_MACHINE, "Pause in menu", pause_menu ? "yes" : "no", sel, 1); break;
			case MI_CONTROLS: osd_item(l, IC_JOYSTICK, "Controls", IC_RARROW, sel, 0); break;
			case MI_VIDEO:    osd_item(l, IC_VIDEO, "Video", IC_RARROW, sel, 0); break;
			case MI_SOUND:    osd_item(l, IC_AUDIO, "Sound", IC_RARROW, sel, 0); break;
			case MI_EXIT:     osd_item(l, IC_EXIT, "Exit menu", 0, sel, 0); break;
			}
			if (item_off(i)) osd_style(l, ST_DIM);
		}
		osd_rule(1 + MI_SAVE); osd_rule(1 + MI_COLD); osd_rule(1 + MI_PAUSE); osd_rule(1 + MI_SOUND);
		if (!sd_mounted) draw_footer("No SD card / FAT32", 1);
		else if (status_msg[0]) draw_footer(status_msg, 1);
		else if (!(st & CS_GAME)) draw_footer("Choose a game: Game", 0);
		else if (menu_sel == MI_GENIE && !gg_count) draw_footer("Codes: /nes/cheats/<game>.txt", 0);
		else if (menu_sel == MI_MIRROR || menu_sel == MI_COLD) draw_footer("Reloads the game", 0);
#ifdef LITE
		else if (menu_sel == MI_PAUSE) draw_footer("The game held still behind", 0);
#else
		else if (menu_sel == MI_PAUSE) draw_footer("Picture off while paused", 0);
#endif
		else draw_footer("Enter select   Esc close", 0);
	}
	else if (menu_mode == M_CONTROLS) {
		draw_title("Controls");
		for (int i = 0; i < CONTROLS_ITEMS; i++) {
			int sel = i == menu_sel, l = 1 + i;
			int listening = sel && (cap_state == 1 || cap_state == 2);
			if (i == MC_MDPAD)         osd_item(l, IC_JOYSTICK, "Mega Drive pads", onoff(mdpad), sel, 1);
			else if (i == MC_PORT)     osd_item(l, IC_JOYSTICK, "Player 1", joyswap ? "left port" : "right port", sel, 1);
			else if (i < MC_TURBO)     osd_item(l, IC_JOYSTICK, nes_btn_names[i - MC_BTN0],
			                                    listening ? "press a button" : pad_btn_names[btn_src[i - MC_BTN0]], sel, 1);
			else if (i < MC_DEFAULT) {
				int t = turbo[i - MC_TURBO];
				osd_item(l, IC_JOYSTICK, i == MC_TURBO ? "Turbo A" : "Turbo B",
				         listening ? "press a button" : t ? pad_btn_names[t - 1] : "off", sel, 1);
			}
			else if (i == MC_DEFAULT)  osd_item(l, IC_RESET, "Default buttons", 0, sel, 0);
			else if (i == MC_KEYS)     osd_item(l, IC_KEYBOARD, "Keyboard", IC_RARROW, sel, 0);
			else                       osd_item(l, IC_EXIT, "Back", 0, sel, 0);
		}
		osd_rule(1 + MC_PORT); osd_rule(MC_TURBO); osd_rule(MC_DEFAULT); osd_rule(1 + MC_KEYS);
		if (menu_sel == MC_MDPAD) draw_footer("Start + Z: menu", 0);
		else if (menu_sel >= MC_TURBO && menu_sel < MC_DEFAULT) draw_footer("15 presses a second", 0);
		else if (menu_sel >= MC_BTN0 && menu_sel < MC_TURBO) draw_footer("\x1e \x1f change  Enter: listen", 0);
		else if (menu_sel >= MC_DEFAULT) draw_footer("Enter select   Esc back", 0);
		else draw_footer("\x1e \x1f change   Esc back", 0);
	}
	else if (menu_mode == M_KEYS) {
		draw_title("Keyboard");
		for (int i = 0; i < KEYS_ITEMS; i++) {
			int sel = i == menu_sel, l = 1 + i;
			if (i < KB_DEFAULT) {
				char kn[12];
				input_key_name(kbd_keys[i], kn);
				osd_item(l, IC_KEYBOARD, nes_btn_names[i], (sel && kcap == i) ? "press a key" : kn, sel, 0);
			}
			else if (i == KB_DEFAULT) osd_item(l, IC_RESET, "Default keys", 0, sel, 0);
			else                      osd_item(l, IC_EXIT, "Back", 0, sel, 0);
		}
		osd_rule(KB_DEFAULT);
		draw_footer(kcap >= 0 ? "Press a key   Esc: keep it" : menu_sel < KB_DEFAULT ? "Enter, then press the key" : "Arrows: the d-pad", 0);
	}
	else if (menu_mode == M_VIDEO) {
		draw_title("Video");
		for (int i = 0; i < VIDEO_ITEMS; i++) {
			int sel = i == menu_sel, l = 1 + i;
			switch (i) {
			case MV_SYS:    osd_item(l, IC_MACHINE, "System", sys_names[sys_type], sel, 1); break;
			case MV_PAL:    osd_item(l, IC_VIDEO, "Palette", palette == 15 && !pal_ok ? "Custom: no file" : pal_names[palette], sel, 1); break;
			case MV_SCAN:   osd_item(l, IC_VIDEO, "Scanlines", scan_names[scanlines], sel, 1); break;
			case MV_CROP:   osd_item(l, IC_VIDEO, "Overscan", crop_names[crop], sel, 1); break;
#ifdef LITE
			case MV_HDMIV:  osd_item(l, IC_VIDEO, "HDMI video", hdmi576 ? "576p 50 Hz" : "480p 60 Hz", sel, 1); break;
#else
			case MV_HDMIV:  osd_item(l, IC_VIDEO, "HDMI video", hdmi720 ? "720p (VGA off)" : "480p", sel, 1); break;
#endif
			case MV_ASPECT: osd_item(l, IC_VIDEO, "Aspect ratio", aspect_names[aspect], sel, 1); break;
			case MV_EDGE:   osd_item(l, IC_VIDEO, "Pixel edges", (hdmi720 && aspect >= 2) ? "sharp (even)" : soft ? "soft" : "sharp", sel, 1); break;
			case MV_VGA:    osd_item(l, IC_VIDEO, "VGA output", rgb15 ? "15 kHz RGB" : hdmi720 ? "off (720p)" : "480p", sel, 1); break;
			case MV_SYNC:   osd_item(l, IC_VIDEO, "15 kHz sync", sync_sep ? "separate H + V" : "composite", sel, 1); break;
			case MV_BACK:   osd_item(l, IC_EXIT, "Back", 0, sel, 0); break;
			}
			if (item_off(i)) osd_style(l, ST_DIM);
		}
#ifdef LITE
		osd_rule(1 + MV_CROP); osd_rule(1 + MV_ASPECT); osd_rule(1 + MV_SYNC);
#else
		osd_rule(1 + MV_CROP); osd_rule(1 + MV_EDGE); osd_rule(1 + MV_SYNC);
#endif
		if (menu_sel == MV_SYS && sys_type) draw_footer("PAL/Dendy: 50 Hz", 0);
		else if (menu_sel == MV_PAL && palette == 15) draw_footer(pal_ok ? "From /nes/palette.pal" : "Put /nes/palette.pal (192 B)", !pal_ok);
#ifdef LITE
		else if (menu_sel == MV_HDMIV) draw_footer(hdmi576 ? "60 Hz games: 1 frame in 6 left out" : "PAL games: 576p 50 Hz", 0);
#else
		else if (menu_sel == MV_HDMIV) draw_footer(hdmi720 ? "1280x720, VGA connector off" : "720x480, VGA too", 0);
#endif
		else if (menu_sel == MV_EDGE) draw_footer("Soft blends uneven dots", 0);
		else if (menu_sel == MV_VGA && rgb15) draw_footer("15 kHz: CRT, SCART", 0);
		else if (menu_sel == MV_SYNC) draw_footer("Composite: on the HSYNC pin", 0);
		else draw_footer("\x1e \x1f change   Esc back", 0);
	}
	else if (menu_mode == M_SOUND) {
		draw_title("Sound");
		for (int i = 0; i < SOUND_ITEMS; i++) {
			int sel = i == menu_sel, l = 1 + i;
			if (i < MS_CART) osd_item(l, IC_AUDIO, chan_names[i], onoff(!((chan_off >> i) & 1)), sel, 1);
			else switch (i) {
			case MS_CART:   osd_item(l, IC_AUDIO, "Cartridge sound", lv_names[cart_lv], sel, 1); break;
			case MS_SPREAD: osd_item(l, IC_AUDIO, "Stereo spread", spread_names[spread], sel, 1); break;
			case MS_FILTER: osd_item(l, IC_AUDIO, "Filter", filter_names[filter], sel, 1); break;
			case MS_HDMI:   osd_item(l, IC_AUDIO, "HDMI audio", hdmi_audio ? "on" : "off (DVI)", sel, 1); break;
			case MS_HVOL:   osd_item(l, IC_AUDIO, "HDMI volume", vol_names[hdmi_vol], sel, 1); break;
			case MS_JVOL:   osd_item(l, IC_AUDIO, "Jack volume", vol_names[jack_vol], sel, 1); break;
			case MS_JACK:   osd_item(l, IC_AUDIO, "Jack output", onoff(jack_on), sel, 1); break;
			case MS_BACK:   osd_item(l, IC_EXIT, "Back", 0, sel, 0); break;
			}
		}
		osd_rule(MS_CART); osd_rule(1 + MS_FILTER); osd_rule(1 + MS_JACK);
#ifdef LITE
		if (menu_sel == MS_CART) draw_footer("VRC6, Namco 163, Sunsoft 5B", 0);
#else
		if (menu_sel == MS_CART) draw_footer("VRC6/7, MMC5, Namco, FDS, 5B", 0);
#endif
		else if (menu_sel == MS_SPREAD) draw_footer("Square 1 left, square 2 right", 0);
		else if (menu_sel == MS_FILTER) draw_footer(filter == 1 ? "90/440 Hz, 14 kHz" : filter == 2 ? "37 Hz, 14 kHz" : "As the chip makes it", 0);
		else draw_footer("\x1e \x1f change   Esc back", 0);
	}
	else {
		draw_title("Choose a game");
		for (int i = 0; i < 13; i++) {
			int n = menu_top + i;
			if (i >= wn) break;
			const char *ic = ISDIR(n) ? (strcmp(FNAME(n), "..") ? IC_FOLDER : IC_PARENT) :
			                 !strcasecmp(ext_of(FNAME(n)), ".fds") ? IC_FLOPPY : IC_FILE;
			const char *nm = !strcmp(FNAME(n), "..") ? "Parent folder" :
			                 is_card_name(FNAME(n)) ? (FNAME(n)[0] == '0' ? "SD card 0" : "SD card 1") : FNAME(n);
			char nb[29];                         // 28 columns; a longer name scrolls when selected
			strlcpy_(nb, nm, sizeof(nb));
			osd_item(2 + i, ic, nb, 0, n == menu_sel, 0);
			if (n == menu_sel) scroll_set(2 + i, 3, 28, nm);
		}
		osd_scrollbar(2, 13, menu_top, 13, file_count);
		char v[40];
		snprintf_(v, sizeof(v), " %s", cur_dir[0] ? cur_dir : "/");
		osd_print(1, v, 0);
		osd_style(1, ST_DIM);
		osd_rule(1);
		if (!file_count) osd_item(3, 0, "Nothing here", 0, 0, 0);
		if (status_msg[0]) draw_footer(status_msg, 1);
#ifdef LITE
		else draw_footer(".nes games", 0);
#else
		else draw_footer(".nes .fds .nsf", 0);
#endif
	}
	osd_update();
}

static void menu_open(void)
{
	input_menu_opened();
	menu_mode = M_MAIN; menu_sel = 0;
	status_msg[0] = 0;
	osd_show(1);
	status_write();
	draw_menu();
}

static void menu_close(void) { cap_state = 0; kcap = -1; input_key_capture(0); osd_show(0); pads_hold = 1; status_write(); }

static void open_files(void)
{
	menu_back_sel = menu_sel;
	menu_mode = M_FILES;
	status_msg[0] = 0;
	const char *current = game_path;
	if (current[0]) {
		strlcpy_(cur_dir, current, sizeof(cur_dir));
		char *s = strrchr(cur_dir, '/'); if (s) *s = 0;
		DIR d; if (f_opendir(&d, cur_dir[0] ? cur_dir : "/") != FR_OK) strcpy(cur_dir, HOME); else f_closedir(&d);
	}
	else {
		DIR d; if (f_opendir(&d, HOME) == FR_OK) { f_closedir(&d); strcpy(cur_dir, HOME); } else strcpy(cur_dir, "/");
	}
	// from the current game on (or wherever its name would come)
	win_start(current[0] ? basename_(current) : 0);
}

static void files_back(void) { menu_mode = M_MAIN; menu_sel = menu_back_sel; }

// the game again from its file (cold reset, a change of mirroring)
static void reload_game(void)
{
	if (!(CORE_ST & CS_GAME) || !game_path[0]) { strlcpy_(status_msg, "No game", sizeof(status_msg)); return; }
	static char path[PATH_LEN];
	strlcpy_(path, game_path, sizeof(path));
	draw_footer("Loading...", 0); osd_update();
	if (load_game(path)) menu_close();
}

static void step(uint8_t *v, int n, int d) { *v = (*v + (d < 0 ? n - 1 : 1)) % n; }

static void menu_key(int k)
{
	int d = k == MK_LEFT ? -1 : 1;
	int change = k == MK_LEFT || k == MK_RIGHT || k == MK_ENTER;
	if (cap_state) { cap_state = 0; draw_menu(); return; }   // listening for a pad button: any key cancels
	if (kcap >= 0) { kcap = -1; input_key_capture(0); draw_menu(); return; }   // (a joystick while listening for a key)
	if (menu_mode != M_FILES && (k == MK_UP || k == MK_DOWN)) {
		int n = items();
		for (int t = 0; t < n; t++) {
			menu_sel = (menu_sel + (k == MK_UP ? n - 1 : 1)) % n;
			if (!item_off(menu_sel)) break;
		}
		status_msg[0] = 0;
	}
	else if (menu_mode == M_MAIN) {
		if (k == MK_ESC || k == MK_BACK) { menu_close(); return; }
		if (change) switch (menu_sel) {
			case MI_GAME:     if (k != MK_LEFT) open_files(); break;
			case MI_SIDE:     if (is_fds) { fds_side = (fds_side + (d < 0 ? fds_sides : 1)) % (fds_sides + 1); status_write(); } break;
			case MI_EJECT:    if (k == MK_ENTER && is_fds) { pulse(ST_FDS_EJECT); menu_close(); return; } break;
			case MI_SAVE:
				if (k == MK_ENTER)
					strlcpy_(status_msg, !save_size ? "No battery RAM" : save_now() ? "Saved" : "Can't write the save", sizeof(status_msg));
				break;
			case MI_RESET:    if (k == MK_ENTER) { nes_reset(); menu_close(); return; } break;
			case MI_COLD:     if (k == MK_ENTER) { reload_game(); if (!osd_visible()) return; } break;
			case MI_MIRROR:   mirror = !mirror; cfg_save(); status_write(); reload_game(); if (!osd_visible()) return; break;
			case MI_GENIE:    if (gg_count) { genie = !genie; status_write(); cfg_save(); } break;
			case MI_PAUSE:    pause_menu = !pause_menu; status_write(); cfg_save(); break;
			case MI_CONTROLS: if (k != MK_LEFT) { menu_mode = M_CONTROLS; menu_sel = 0; } break;
			case MI_VIDEO:    if (k != MK_LEFT) { menu_mode = M_VIDEO; menu_sel = 0; } break;
			case MI_SOUND:    if (k != MK_LEFT) { menu_mode = M_SOUND; menu_sel = 0; } break;
			case MI_EXIT:     if (k == MK_ENTER) { menu_close(); return; } break;
		}
	}
	else if (menu_mode == M_CONTROLS) {
		if (k == MK_ESC || k == MK_BACK || (k == MK_ENTER && menu_sel == MC_BACK)) { menu_mode = M_MAIN; menu_sel = MI_CONTROLS; }
		else if (menu_sel == MC_KEYS) { if (k != MK_LEFT && change) { menu_mode = M_KEYS; menu_sel = 0; } }
		else if (change) {
			if (menu_sel == MC_MDPAD) mdpad = !mdpad;
			else if (menu_sel == MC_PORT) joyswap = !joyswap;
			else if (menu_sel < MC_DEFAULT) {
				if (k == MK_ENTER) { cap_state = 1; cap_turbo = menu_sel >= MC_TURBO; draw_menu(); return; }   // listen for a pad button
				if (menu_sel < MC_TURBO) { uint8_t *b = &btn_src[menu_sel - MC_BTN0]; *b = (*b + (d < 0 ? 7 : 1)) & 7; }
				else step(&turbo[menu_sel - MC_TURBO], 9, d);
				pad_map_write();
			}
			else if (menu_sel == MC_DEFAULT && k == MK_ENTER) { memcpy(btn_src, btn_default, 4); turbo[0] = 5; turbo[1] = 6; pad_map_write(); }
			else { draw_menu(); return; }
			status_write(); cfg_save();
		}
	}
	else if (menu_mode == M_KEYS) {
		if (k == MK_ESC || k == MK_BACK || (k == MK_ENTER && menu_sel == KB_BACK)) { menu_mode = M_CONTROLS; menu_sel = MC_KEYS; }
		else if (k == MK_ENTER && menu_sel < KB_DEFAULT) { kcap = menu_sel; input_key_capture(1); }
		else if (k == MK_ENTER && menu_sel == KB_DEFAULT) { input_keys_default(); input_release_all(); cfg_save(); }
	}
	else if (menu_mode == M_VIDEO) {
		if (k == MK_ESC || k == MK_BACK || (k == MK_ENTER && menu_sel == MV_BACK)) { menu_mode = M_MAIN; menu_sel = MI_VIDEO; }
		else if (change) {
			switch (menu_sel) {
			case MV_SYS:    step(&sys_type, 3, d); break;
			case MV_PAL:    step(&palette, 16, d); if (palette == 15) pal_load(); break;
			case MV_SCAN:   scanlines = (scanlines + d) & 3; break;
			case MV_CROP:   step(&crop, 6, d); break;
#ifdef LITE
			case MV_HDMIV:  hdmi576 = !hdmi576; break;
#else
			case MV_HDMIV:  hdmi720 = !hdmi720; if (hdmi720) rgb15 = 0; else if (aspect == 3) aspect = 0; break;   // (15 kHz RGB runs from the 480p clocks)
#endif
			case MV_ASPECT: step(&aspect, hdmi720 ? 4 : 3, d); break;
			case MV_EDGE:   soft = !soft; break;
			case MV_VGA:    rgb15 = !rgb15; if (rgb15) { hdmi720 = 0; if (aspect == 3) aspect = 0; } break;
			case MV_SYNC:   sync_sep = !sync_sep; break;
			}
			status_write(); set_video(); cfg_save();
		}
	}
	else if (menu_mode == M_SOUND) {
		if (k == MK_ESC || k == MK_BACK || (k == MK_ENTER && menu_sel == MS_BACK)) { menu_mode = M_MAIN; menu_sel = MI_SOUND; }
		else if (change) {
			if (menu_sel < MS_CART) chan_off ^= 1u << (menu_sel - MS_CH0);
			else switch (menu_sel) {
			case MS_CART:   step(&cart_lv, 6, d); break;
			case MS_SPREAD: step(&spread, 3, d); break;
			case MS_FILTER: step(&filter, 3, d); break;
			case MS_HDMI:   hdmi_audio = !hdmi_audio; break;
			case MS_HVOL:   if (d < 0) { if (hdmi_vol) hdmi_vol--; } else if (hdmi_vol < 8) hdmi_vol++; break;
			case MS_JVOL:   if (d < 0) { if (jack_vol) jack_vol--; } else if (jack_vol < 8) jack_vol++; break;
			case MS_JACK:   jack_on = !jack_on; break;
			}
			status_write(); set_video(); audio_write(); cfg_save();
		}
	}
	else {
		switch (k) {
		// (the window follows the selection: a line at a time, or a page)
		case MK_UP:
			if (menu_sel <= 0) break;
			if (--menu_sel < menu_top) {
				int e = menu_top + wn - 1;
				win_load(SLOTP(wn - 1), 2); menu_top = e - wn;
				if (wn < WIN) { win_load(0, 0); menu_top = 0; }   // (a short window near the top: show all it can)
			}
			break;
		case MK_DOWN:
			if (menu_sel >= file_count - 1) break;
			if (++menu_sel >= menu_top + wn) { win_load(SLOTP(0), 0); menu_top++; }
			break;
		case MK_LEFT:
			if (menu_top < WIN) win_start(0);
			else { win_load(SLOTP(0), 2); menu_top -= wn; menu_sel = menu_top; }
			break;
		case MK_RIGHT:
			if (menu_top + wn < file_count) { menu_top += wn; win_load(SLOTP(wn - 1), 0); menu_sel = menu_top; }
			else if (file_count) menu_sel = file_count - 1;
			break;
		case MK_ESC: case MK_BACK: files_back(); break;
		case MK_ENTER:
			if (!file_count) break;
			if (ISDIR(menu_sel)) {
				if (!strcmp(FNAME(menu_sel), "..")) { char *s = strrchr(cur_dir, '/'); if (s) *s = 0; }
				else if (is_card_name(FNAME(menu_sel))) strlcpy_(cur_dir, FNAME(menu_sel), sizeof(cur_dir));
				else { strlcat_(cur_dir, "/", sizeof(cur_dir)); strlcat_(cur_dir, FNAME(menu_sel), sizeof(cur_dir)); }
				win_start(0);
			}
			else {
				static char path[PATH_LEN];   // (static: load_game's calls go deep)
				snprintf_(path, sizeof(path), "%s/%s", cur_dir, FNAME(menu_sel));
				status_msg[0] = 0;
				draw_footer("Loading...", 0); osd_update();
				if (load_game(path)) { files_back(); menu_close(); return; }   // straight into the game
				// (loading used the scratch buffer: the window again, on the game)
				win_start(basename_(path));
			}
			break;
		default:
			// a letter: to the first game from that letter on
			if (k > 0 && k < 0x100) { char l[2] = { (char)k, 0 }; win_start(l); }
			break;
		}
	}
	draw_menu();
}

// the Keyboard page listening: the key pressed becomes the line's
static void key_capture_poll(void)
{
	int c = input_key_captured();
	if (!c) return;
	if (c > 0) { kbd_keys[kcap] = c; input_release_all(); cfg_save(); }
	kcap = -1;
	draw_menu();
}

// the menu with a joystick: directions move (repeating while held),
// fire 1 = Enter, fire 2 = back.  Either port.
static void joy_menu_poll(void)
{
	static uint32_t prev, t_next;
	uint32_t in = INPUTS, j = (in & 0x3F) | ((in >> 8) & 0x3F);   // {fire2, fire1, up, down, left, right}
	uint32_t now = millis(), pressed = j & ~prev;
	if (pressed & 0x08) input_menu_push(MK_UP);
	if (pressed & 0x04) input_menu_push(MK_DOWN);
	if (pressed & 0x02) input_menu_push(MK_LEFT);
	if (pressed & 0x01) input_menu_push(MK_RIGHT);
	if (pressed & 0x10) input_menu_push(MK_ENTER);
	if (pressed & 0x20) input_menu_push(MK_ESC);
	if (pressed & 0x0F) t_next = now + 400;
	else if ((j & 0x0C) && (int32_t)(now - t_next) >= 0) {
		input_menu_push((j & 0x08) ? MK_UP : MK_DOWN);
		t_next = now + 80;
	}
	prev = j;
}

// Start + Z on a 6-button Mega Drive pad (either port, with "Mega Drive pads"
// on) opens and closes the menu.  The console sees no pad while the menu is
// open, nor afterwards until every button is up, so the press that closes the
// menu does nothing in the game.
static void pad_menu_poll(void)
{
	static uint8_t was;
	uint32_t raw = JOY_RAW;
	uint32_t r = (raw | (raw >> 11)) & 0x7FF;   // {start, A, X, Y, Z, fire 2, fire 1, up, down, left, right}
	uint8_t on = (r & 0x440) == 0x440;          // Start and Z
	if (on && !was) { input_menu_toggle(); pads_hold = 1; status_write(); }
	was = on;
	if (pads_hold && !osd_visible() && !r && !(raw & 0xC00000)) { pads_hold = 0; status_write(); }
}

// The Controls page listening for a pad button (either port): the first one
// pressed, of B C A X Y Z Start Mode, becomes the selected NES button's (any
// key gives up: menu_key)
static void capture_poll(void)
{
	static const uint8_t bit[8] = { 4, 5, 9, 8, 7, 6, 10, 11 };   // pad buttons 0..7 in r
	uint32_t raw = JOY_RAW;
	// {mode, start, A, X, Y, Z, fire 2, fire 1}, directions left out
	uint32_t r = ((raw | raw >> 11) & 0x7F0) | ((raw >> 11 | raw >> 12) & 0x800);
	if (cap_state != 2) {
		if (r) return;
		cap_state = cap_state == 1 ? 2 : 0;
	}
	else {
		if (!r) return;
		for (int i = 0; i < 8; i++) if ((r >> bit[i]) & 1) {
			if (cap_turbo) turbo[menu_sel - MC_TURBO] = i + 1; else btn_src[menu_sel - MC_BTN0] = i;
			break;
		}
		pad_map_write(); cfg_save();
		cap_state = 3;
	}
	draw_menu();
}

// ------------------------------------------------------------ main
int main(void)
{
	POST = 0x01;
	printf_("\n" VERSION " " MACHINE "\n");
	STATUS = 0;
	set_video();
	osd_show(0);
	input_init();
	KBD_PADS = 0;

	for (int tries = 0; tries < 3 && !card_ok[0]; tries++) {
		card_ok[0] = f_mount(&fs[0], "0:", 1) == FR_OK;
		if (!card_ok[0]) delay_ms(200);
	}
	card_ok[1] = f_mount(&fs[1], "1:", 1) == FR_OK;
	sd_mounted = card_ok[0] | card_ok[1];
	{
		FILINFO fi;
		int has0 = card_ok[0] && f_stat("0:" HOME, &fi) == FR_OK;
		int has1 = card_ok[1] && f_stat("1:" HOME, &fi) == FR_OK;
		home_card = (!has0 && has1) || (!card_ok[0] && card_ok[1]);
		f_chdrive(home_card ? "1:" : "0:");
		printf_("sd: SD0 %s, SD1 %s; " HOME " on SD%d\n", card_ok[0] ? (has0 ? "with " HOME : "mounted") : "none",
		        card_ok[1] ? (has1 ? "with " HOME : "mounted") : "none", home_card);
	}
	if (sd_mounted) { cfg_load(); pal_load(); }
	set_video();
	status_write();
	pad_map_write();
	audio_write();

	// the SRAM is cleared at power-on
	while (!(CORE_ST & CS_SRAM)) ;
#ifdef SIM
	{ FILINFO fi; if (f_stat(HOME "/sim.nes", &fi) == FR_OK) printf_("sim: game %s\n", load_game(HOME "/sim.nes") ? "in" : status_msg); }
#else
	// the last game again
	if (sd_mounted && game_path[0]) { FILINFO fi; if (f_stat(game_path, &fi) != FR_OK || !load_game(game_path)) game_path[0] = 0; }
#endif
	if (!(CORE_ST & CS_GAME)) menu_open();

	for (;;) {
		input_poll();
		pulse_poll();
		if (!list_busy()) save_poll();      // (not while the game list has the scratch buffer)
		POST = 0x80 | ((millis() >> 9) & 0x3F);
		pad_menu_poll();
		if (input_take_menu_toggle()) { if (osd_visible()) menu_close(); else menu_open(); }
		if (input_take_reset()) nes_reset();
		if (osd_visible()) {
			if (cap_state) capture_poll(); else joy_menu_poll();
			if (kcap >= 0) key_capture_poll();
			menu_tick();
			int k; while ((k = input_menu_key())) menu_key(k);
		}
	}
}
