#ifndef INPUT_H
#define INPUT_H

#include <stdint.h>

enum { MK_UP = 0x100, MK_DOWN, MK_LEFT, MK_RIGHT, MK_ENTER, MK_ESC, MK_BACK };

#define MISC_DVI         0x04
#define MISC_REBOOT_NEXT 0x80

void input_init(void);
void input_poll(void);
void input_release_all(void);
void input_menu_opened(void);                    // release every key the MTX holds
int  input_menu_key(void);
void input_menu_push(int k);
int  input_take_menu_toggle(void);
void input_menu_toggle(void);                    // as the menu key does (Start + Z on a pad)
int  input_take_reset(void);

// NESNext 0.6: the keys for NES A, B, Select, Start (PS/2 set 2 codes,
// 0x100 | code for the E0 ones), and the menu listening for one
extern uint16_t kbd_keys[4];
void input_keys_default(void);
void input_key_capture(int on);
int  input_key_captured(void);                   // 0 nothing yet, -1 given up, else the key
void input_key_name(int code, char *out);        // out: 12 bytes

#endif
