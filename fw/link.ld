/* NESNext control CPU: 64 KB block RAM at 0 */
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 64K }
SECTIONS {
	.text : { *(.text.start) *(.text*) *(.rodata*) *(.srodata*) } > RAM
	.data : { *(.data*) *(.sdata*) } > RAM
	.bss (NOLOAD) : { . = ALIGN(4); __bss_start = .; *(.bss*) *(.sbss*) *(COMMON) . = ALIGN(4); __bss_end = .; } > RAM
	__stack_top = ORIGIN(RAM) + LENGTH(RAM);
	/* NESNext 0.4, after SNESNext 0.19 (whose stack ran down into FatFs's
	   data and lost the card): the link fails if under 4 KB is left for the
	   stack.  A game loaded from the menu's list needs about 1.2 KB. */
	ASSERT(__stack_top - __bss_end >= 4096, "firmware too big: under 4 KB left for the stack")
	/DISCARD/ : { *(.comment) *(.riscv.attributes) }
}
