// NESNext Verilator harness: the four clocks at their own rates (clk_sys 50,
// clk_mem 85.94, clk_nes = clk_mem / 4 in phase, clk_vid 25.31 MHz), SD card
// models on FAT images, UART console, VGA frame capture, HDMI packet check,
// Next membrane keys, joystick buttons.
//   Vtb sd.img [max_ms]
//   TB_KEY=ms:row:col[:dur][,...]   hold a Next membrane key (200 ms)
//   TB_JOY=ms:bits[:dur][,...]      hold joystick pins low (bits of {p9, p6, p4, p3, p2, p1})
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cstdint>
#include <vector>
#include <string>
#include "Vtb.h"
#include "verilated.h"
#include "hdmi_decode.h"
static Hdmi hdmi;
static Vtb *top;

// ------------------------------------------------------------ SD card
struct SdCard {
	int which = 0;
	FILE *img = nullptr;
	bool cs_prev = true, sclk_prev = false;
	uint8_t rx = 0; int rx_bits = 0;
	uint8_t tx = 0xFF; int tx_bits = 0;
	std::vector<uint8_t> out;
	uint8_t cmdbuf[6]; int cmdlen = 0;
	bool app = false, idle = true;
	int wr_state = 0; uint32_t wr_lba = 0; int wr_count = 0; uint8_t wr_buf[512];
	uint64_t reads = 0, writes = 0;
	bool mb = false; uint32_t mb_lba = 0;
	void queue(uint8_t b) { out.push_back(b); }
	bool bad_crc() { const char *e = getenv("SD_BADCRC"); return e && reads < (uint64_t)atoi(e); }   // test: first N blocks arrive damaged
	void queue_crc(const uint8_t *b) {
		uint16_t c = 0;
		for (int i = 0; i < 512; i++) { c ^= b[i] << 8; for (int k = 0; k < 8; k++) c = (c & 0x8000) ? (c << 1) ^ 0x1021 : c << 1; }
		if (bad_crc()) c ^= 1;
		queue(c >> 8); queue(c & 0xFF);
	}
	void queue_block(uint32_t lba) {
		queue(0xFF); queue(0xFE);
		uint8_t b[512]; memset(b, 0, 512);
		fseek(img, (long)lba * 512, SEEK_SET); if (fread(b, 1, 512, img) != 512) {}
		for (int i = 0; i < 512; i++) queue(b[i]);
		queue_crc(b);
		reads++;
	}
	void command(uint8_t c, uint32_t arg) {
		queue(0xFF);
		if (app) {
			app = false;
			if (c == 41) { idle = false; queue(0x00); return; }
			queue(idle ? 1 : 0); return;
		}
		switch (c) {
		case 0:  idle = true; queue(0x01); break;
		case 8:  queue(0x01); queue(0); queue(0); queue(1); queue(0xAA); break;
		case 55: app = true; queue(idle ? 1 : 0); break;
		case 58: queue(0x00); queue(0xC0); queue(0xFF); queue(0x80); queue(0x00); break;
		case 16: queue(0x00); break;
		case 17: queue(0x00); queue_block(arg); break;
		case 18: queue(0x00); mb = true; mb_lba = arg; queue_block(mb_lba++); break;
		case 12: out.clear(); mb = false; queue(0xFF); queue(0x00); queue(0x00); queue(0x00); queue(0xFF); break;
		case 24: queue(0x00); wr_state = 1; wr_lba = arg; break;
		default: queue(0x04); break;
		}
	}
	void byte_in(uint8_t b) {
		if (wr_state == 1) { if (b == 0xFE) { wr_state = 2; wr_count = 0; } return; }
		if (wr_state == 2) {
			if (wr_count < 512) wr_buf[wr_count] = b;
			if (++wr_count == 514) {
				fseek(img, (long)wr_lba * 512, SEEK_SET); fwrite(wr_buf, 1, 512, img); fflush(img);
				writes++;
				queue(0x05); queue(0x00); queue(0x00); queue(0xFF);
				wr_state = 0;
			}
			return;
		}
		if (cmdlen == 0 && (b & 0xC0) != 0x40) return;
		cmdbuf[cmdlen++] = b;
		if (cmdlen == 6) {
			cmdlen = 0;
			command(cmdbuf[0] & 0x3F, (cmdbuf[1] << 24) | (cmdbuf[2] << 16) | (cmdbuf[3] << 8) | cmdbuf[4]);
		}
	}
	void load_tx() {
		if (out.empty() && mb) queue_block(mb_lba++);
		if (!out.empty()) { tx = out.front(); out.erase(out.begin()); } else tx = 0xFF;
		tx_bits = 0;
	}
	void tick() {
		bool cs = (which ? top->sd_cs1_n : top->sd_cs_n) || !img, sclk = top->sd_sclk;
		if (cs) { cmdlen = 0; rx_bits = 0; cs_prev = cs; sclk_prev = sclk; return; }
		if (cs_prev && !cs) { rx_bits = 0; load_tx(); }
		if (!sclk_prev && sclk) {
			rx = (rx << 1) | (top->sd_mosi & 1);
			if (++rx_bits == 8) { rx_bits = 0; byte_in(rx); }
		}
		if (sclk_prev && !sclk) { if (++tx_bits == 8) load_tx(); }
		top->sd_miso = (tx >> (7 - tx_bits)) & 1;
		cs_prev = cs; sclk_prev = sclk;
	}
} sd, sd1;

// ------------------------------------------------------------ UART (115200 at 50 MHz: 434 clocks a bit)
struct Uart {
	int state = -1; int cnt = 0; uint8_t byte = 0; bool prev = true;
	std::string line;
	void tick() {
		bool tx = top->uart_tx;
		if (state < 0) { if (prev && !tx) { state = 0; cnt = 434 + 217; byte = 0; } }
		else if (--cnt == 0) {
			if (state < 8) { byte |= (tx ? 1 : 0) << state; state++; cnt = 434; }
			else {
				state = -1;
				if (byte == '\n') { printf("[fw] %s\n", line.c_str()); fflush(stdout); line.clear(); }
				else if (byte != '\r') line += (char)byte;
			}
		}
		prev = tx;
	}
} uart;

// ------------------------------------------------------------ VGA capture (clk_vid): from the syncs
struct Video {
	static const int W = 840, H = 600;
	int x = 0, y = 0, frames = 0, lines = 0, last_lines = 0, line_len = 0; bool hs_prev = true, vs_prev = true;
	std::vector<uint32_t> fb = std::vector<uint32_t>(W * H, 0);
	void save(const char *name) {
		FILE *f = fopen(name, "wb");
		fprintf(f, "P6\n%d %d\n255\n", W, H);
		for (int i = 0; i < W * H; i++) { uint32_t p = fb[i]; fputc(p >> 16, f); fputc(p >> 8, f); fputc(p, f); }
		fclose(f);
	}
	// RGB15=1: 15 kHz RGB, composite sync on HSYNC; frames start at the first
	// long (vertical) sync pulse; stored half width
	bool c15 = getenv("RGB15") != nullptr, in_v = false; int low = 0;
	void tick() {
		if (c15) {
			bool cs = top->vga_hs;
			if (!cs) low++;
			if (hs_prev && !cs) { if (x > 0) line_len = x; x = 0; y++; lines++; }
			else x++;
			if (!hs_prev && cs) {
				if (low > 600 && !in_v) { in_v = true; y = 0; frames++; last_lines = lines; lines = 0; }
				else if (low <= 600) in_v = false;
				low = 0;
			}
			if (x / 2 < W && y < H) fb[y * W + x / 2] = (top->vga_r << 16) | (top->vga_g << 8) | top->vga_b;
			hs_prev = cs;
			return;
		}
		bool hs = top->vga_hs, vs = top->vga_vs;
		if (vs_prev && !vs) { y = 0; frames++; last_lines = lines; lines = 0; }
		if (hs_prev && !hs) { if (x > 0) line_len = x; x = 0; y++; lines++; } else x++;
		if (x < W && y < H) fb[y * W + x] = (top->vga_r << 16) | (top->vga_g << 8) | top->vga_b;
		hs_prev = hs; vs_prev = vs;
	}
} video;

// ------------------------------------------------------------ HDMI picture capture (clk_vid): from DE
// (720p has no VGA output).  A frame starts at the first DE after 3000+
// clocks without one; HD_EVERY=n saves every n-th as hd_NNN.ppm.
struct HdCap {
	static const int W = 1280, H = 720;
	int x = 0, y = -1, gap = 0, frames = 0, last_h = 0, last_w = 0; bool de_prev = false;
	std::vector<uint32_t> fb = std::vector<uint32_t>(W * H, 0);
	void save(const char *name) {
		FILE *f = fopen(name, "wb");
		fprintf(f, "P6\n%d %d\n255\n", W, H);
		for (int i = 0; i < W * H; i++) { uint32_t p = fb[i]; fputc(p >> 16, f); fputc(p >> 8, f); fputc(p, f); }
		fclose(f);
	}
	void tick(bool de, uint32_t rgb) {
		if (de && !de_prev) {
			if (gap > 3000) {
				if (y >= 0) { frames++; last_h = y + 1;
					static int every = getenv("HD_EVERY") ? atoi(getenv("HD_EVERY")) : 0;
					if (every && frames % every == 0) { char fn[64]; snprintf(fn, sizeof fn, "hd_%03d.ppm", frames); save(fn); } }
				y = 0;
			}
			else if (y >= 0) y++;
			x = 0;
		}
		if (de) { if (y >= 0 && y < H && x < W) fb[y * W + x] = rgb; x++; gap = 0; last_w = x; }
		else gap++;
		de_prev = de;
	}
} hdcap;

// ------------------------------------------------------------ Next membrane keys, joystick
struct Key { double ms; int row, col; double dur = 200; };
static std::vector<Key> keys;
struct Joy { double ms; int bits; double dur = 200; };
static std::vector<Joy> joys;

int main(int argc, char **argv)
{
	Verilated::commandArgs(argc, argv);
	if (argc < 2) { fprintf(stderr, "usage: Vtb sd.img [max_ms]\n"); return 2; }
	sd.img = fopen(argv[1], "r+b");
	if (!sd.img) { perror(argv[1]); return 2; }
	sd1.which = 1;
	double max_ms = argc > 2 ? atof(argv[2]) : 1000;
	if (getenv("TB_KEY")) for (const char *q = getenv("TB_KEY"); *q; ) {
		Key k; int n = sscanf(q, "%lf:%d:%d:%lf", &k.ms, &k.row, &k.col, &k.dur); if (n >= 3) { if (n == 3) k.dur = 200; keys.push_back(k); }
		q = strchr(q, ','); if (!q) break; q++;
	}
	if (getenv("TB_JOY")) for (const char *q = getenv("TB_JOY"); *q; ) {
		Joy j; int n = sscanf(q, "%lf:%i:%lf", &j.ms, &j.bits, &j.dur); if (n >= 2) { if (n == 2) j.dur = 200; joys.push_back(j); }
		q = strchr(q, ','); if (!q) break; q++;
	}
	top = new Vtb;
	top->reset = 1; top->clk_sys = 0; top->clk_mem = 0; top->clk_nes = 0; top->clk_vid = 0; top->sd_miso = 1;
	top->joy_pins = 0x3F; top->keyb_col_n = 0x7F;
	top->eval();
	// half periods in ps
	// NESNext 0.4: clk_mem = 27 MHz x 124/39, clk_vid 27 MHz or 74.25 (720p)
	const double H_SYS = 10000.0, H_MEM = 1e12 / (27e6 * 124.0 / 39.0) / 2, H_V480 = 1e12 / 27e6 / 2, H_V720 = 1e12 / 74.25e6 / 2;
	double H_VID = H_V480;
	double t_sys = H_SYS, t_mem = H_MEM, t_vid = H_VID;
	uint64_t sys_cycles = 0, mem_halves = 0;
	int last_frames = 0, pcm_max = 0;
	uint32_t last_st = 0; uint64_t last_save = 0;
	for (;;) {
		double t = t_sys < t_mem ? t_sys : t_mem; if (t_vid < t) t = t_vid;
		bool e_sys = t_sys <= t + 0.5, e_mem = t_mem <= t + 0.5, e_vid = t_vid <= t + 0.5;
		int hq0 = top->tmds0, hq1 = top->tmds1, hq2 = top->tmds2, hde = top->de_tx; uint32_t hrgb = top->rgb_tx;
		if (e_sys) { top->clk_sys = !top->clk_sys; t_sys += H_SYS; }
		if (e_mem) { top->clk_mem = !top->clk_mem; t_mem += H_MEM; if ((mem_halves++ & 3) == 0) top->clk_nes = !top->clk_nes; }
		if (e_vid) { if (!top->clk_vid) H_VID = top->sel720 ? H_V720 : H_V480; top->clk_vid = !top->clk_vid; t_vid += H_VID; }
		top->eval();
		if (e_vid && top->clk_vid) { video.tick(); hdmi.tick(hq0, hq1, hq2, hrgb, hde); hdcap.tick(hde, hrgb); }
		if (e_sys && top->clk_sys) {
			sys_cycles++;
			if (sys_cycles == 20) top->reset = 0;
			if (top->sd_cs_n && top->sd_cs1_n) top->sd_miso = 1;
			sd.tick(); sd1.tick(); uart.tick();
			if (top->pcm_ce) { static int mn=99999,mx=-99999,cnt=0; int w=(int16_t)top->pcm; if(w<mn)mn=w; if(w>mx)mx=w; if(++cnt%4800==0){printf("[pcm] min %d max %d last %d\n",mn,mx,w);mn=99999;mx=-99999;} int v = (int16_t)top->pcm; if (v < 0) v = -v; if (v > pcm_max) pcm_max = v; }
			double ms = sys_cycles / 50000.0;
			// membrane: a held key pulls its column low while its row is driven
			uint8_t col = 0x7F;
			for (auto &k : keys) if (ms >= k.ms && ms < k.ms + k.dur && !((top->keyb_row_n >> k.row) & 1)) col &= ~(1 << k.col);
			top->keyb_col_n = col;
			uint8_t jp = 0x3F;
			for (auto &j : joys) if (ms >= j.ms && ms < j.ms + j.dur) jp &= ~j.bits;
			top->joy_pins = jp;
			if (top->core_st != last_st) { printf("[tb] %7.2f ms core status %08X\n", ms, top->core_st); last_st = top->core_st; }
			if (top->save_ram != last_save) { last_save = top->save_ram; printf("[tb] %7.2f ms battery RAM %016llX\n", ms, (unsigned long long)last_save); }
			if (ms > max_ms) break;
		}
		if (video.frames != last_frames) {
			last_frames = video.frames;
			double ms = sys_cycles / 50000.0;
			printf("[tb] %6.1f ms  frame %d (%d lines of %d)  sd reads %llu writes %llu  status %08X  nes %u lines %u clks, lock at v %u, %u lines\n", ms, video.frames,
			       video.last_lines, video.line_len, (unsigned long long)sd.reads, (unsigned long long)sd.writes, top->status,
			       (top->vdbg1 >> 20) & 0x3FF, top->vdbg1 & 0xFFFFF, (top->vdbg2 >> 11) & 0x3FF, top->vdbg2 & 0x7FF);
			fflush(stdout);
			static int every = getenv("TB_EVERY") ? atoi(getenv("TB_EVERY")) : 10;
			char fn[64]; snprintf(fn, sizeof fn, "frame_%03d.ppm", video.frames); if (video.frames % every == 0) video.save(fn);
		}
	}
	video.save("frame.ppm");
	hdcap.save("hd.ppm");
	printf("[tb] hdmi picture: %d frames, last %d lines of %d; nes %u lines %u clks, lock at v %u, %u lines\n", hdcap.frames, hdcap.last_h, hdcap.last_w,
	       (top->vdbg1 >> 20) & 0x3FF, top->vdbg1 & 0xFFFFF, (top->vdbg2 >> 11) & 0x3FF, top->vdbg2 & 0x7FF);
	printf("[tb] battery RAM: %016llX\n", (unsigned long long)top->save_ram);
	printf("[tb] audio: largest sample %d\n", pcm_max);
	{ auto &L = hdmi.left; int mn=99999,mx=-99999; for (size_t i = L.size()*3/4; i < L.size(); i++) { if (L[i]<mn) mn=L[i]; if (L[i]>mx) mx=L[i]; } printf("[tb] hdmi audio last quarter: min %d max %d of %zu\n", mn, mx, L.size()); }
	printf("[tb] hdmi picture check: %llu pixels, %llu wrong (pixels %llu to %llu)\n", (unsigned long long)hdmi.video_pixels, (unsigned long long)hdmi.video_mismatch, (unsigned long long)hdmi.first_mm, (unsigned long long)hdmi.last_mm);
	printf("[tb] hdmi: %llu packets, %llu bad ECC, %llu bad structure; ACR %llu (N %u CTS %u), audio %llu (%zu samples), AVI %llu, SPD %llu, audio infoframe %llu\n",
	       (unsigned long long)hdmi.packets, (unsigned long long)hdmi.bad_ecc, (unsigned long long)hdmi.bad_structure,
	       (unsigned long long)hdmi.types[1], hdmi.acr_n, hdmi.acr_cts, (unsigned long long)hdmi.types[2], hdmi.left.size(),
	       (unsigned long long)hdmi.types[0x82], (unsigned long long)hdmi.types[0x83], (unsigned long long)hdmi.types[0x84]);
	top->final();
	delete top;
	return 0;
}
