/*
 * cpu_data.S — GDT/IDT/TSS storage, IST stacks, ISR stub table and
 * base-address accessors for cpu.vl (ROADMAP M3).
 *
 * Storage lives in .bss (zeroed by boot.S) with alignment guaranteed
 * here, since Velo has no file-scope array globals and rejects
 * pointer->integer casts (M3 spikes). Accessors return u64 bases
 * (SysV rax); cpu.vl fills the tables through int->ptr casts.
 */

	.section .bss
	.align 16
	.globl gdt_table
gdt_table:
	.space 1344                   /* 8 per-CPU copies x 168B (21 entries, T88); copy0 = template/BSP */

	.align 16
	.globl idt_table
idt_table:
	.space 32768                  /* 8 per-CPU copies x 4096 (T64/T88) */

	.align 16
	.globl tss_struct
tss_struct:
	.space 104
	.globl tss1_struct
tss1_struct:
	.space 104
	.globl tss2_struct
tss2_struct:
	.space 104
	.globl tss3_struct
tss3_struct:
	.space 104
	.globl tss4_struct
tss4_struct:
	.space 104
	.globl tss5_struct
tss5_struct:
	.space 104
	.globl tss6_struct
tss6_struct:
	.space 104
	.globl tss7_struct
tss7_struct:
	.space 104

	.align 16
	.globl ist_df_stack
ist_df_stack:
	.space 16384
	.globl ist_df_stack_top
ist_df_stack_top:

	.align 16
	.globl ist_pf_stack
ist_pf_stack:
	.space 16384
	.globl ist_pf_stack_top
ist_pf_stack_top:

	/* Per-CPU IST stacks for CPU1 (M17) */
	.align 16
ist_df_stack1_mem:
	.space 16384
	.globl ist_df_stack1_top
ist_df_stack1_top:

	.align 16
ist_pf_stack1_mem:
	.space 16384
	.globl ist_pf_stack1_top
ist_pf_stack1_top:

	/* Per-CPU IST stacks for CPU2/CPU3 (T24) */
	.align 16
ist_df_stack2_mem:
	.space 16384
	.globl ist_df_stack2_top
ist_df_stack2_top:

	.align 16
ist_pf_stack2_mem:
	.space 16384
	.globl ist_pf_stack2_top
ist_pf_stack2_top:

	.align 16
ist_df_stack3_mem:
	.space 16384
	.globl ist_df_stack3_top
ist_df_stack3_top:

	.align 16
ist_pf_stack3_mem:
	.space 16384
	.globl ist_pf_stack3_top
ist_pf_stack3_top:

	/* Per-CPU IST stacks for CPU4..CPU7 (T88) */
	.align 16
ist_df_stack4_mem:
	.space 16384
	.globl ist_df_stack4_top
ist_df_stack4_top:

	.align 16
ist_pf_stack4_mem:
	.space 16384
	.globl ist_pf_stack4_top
ist_pf_stack4_top:

	.align 16
ist_df_stack5_mem:
	.space 16384
	.globl ist_df_stack5_top
ist_df_stack5_top:

	.align 16
ist_pf_stack5_mem:
	.space 16384
	.globl ist_pf_stack5_top
ist_pf_stack5_top:

	.align 16
ist_df_stack6_mem:
	.space 16384
	.globl ist_df_stack6_top
ist_df_stack6_top:

	.align 16
ist_pf_stack6_mem:
	.space 16384
	.globl ist_pf_stack6_top
ist_pf_stack6_top:

	.align 16
ist_df_stack7_mem:
	.space 16384
	.globl ist_df_stack7_top
ist_df_stack7_top:

	.align 16
ist_pf_stack7_mem:
	.space 16384
	.globl ist_pf_stack7_top
ist_pf_stack7_top:

	/* PMM bitmap (ROADMAP M4): 131072 bytes = 1048576 pages = 4 GiB managed (T30) */
	.align 16
	.globl pmm_bitmap
pmm_bitmap:
	.space 131072

	/* VFS buffers (M20): 8-slot sector cache + tags, superblock
	 * scratch, directory copy (2 sectors), fd table (8 x 16 bytes) */
	.align 16
	.globl vfs_cache
vfs_cache:
	.space 4096
	.align 16
	.globl vfs_cache_tags
vfs_cache_tags:
	.space 64
	.globl vfs_cache_use
vfs_cache_use:
	.space 64                     /* per-slot LRU use stamps (T69) */
	.align 16
	.globl vfs_sb
vfs_sb:
	.space 512
	.align 16
	.globl vfs_dir
vfs_dir:
	.space 2048                   /* 32 entries x 64 B (T43: was 16) */
	.align 16
	.globl vfs_fds
vfs_fds:
	.space 128

	/* Boot modules parsed from MB2/PVH info (T13): 8 x {addr,size} */
	.align 16
	.globl boot_modules
boot_modules:
	.space 128

	/* ACPI MADT results (T16): 16 x u64 LAPIC ids, then 4 x
	 * {addr,gsi} IOAPIC entries (16 bytes each) */
	.align 16
	.globl acpi_data
acpi_data:
	.space 320                    /* +192: SRAT nodes; +256: HPET; +272: FADT {smi_cmd,pm1a_cnt,fadt_base,acpi_enable} (T49) */

	/* Serial RX ring (T17): 256 bytes; head/tail/drop scalars
	 * live in serial.vl */
	.align 16
	.globl serial_rx_ring
serial_rx_ring:
	.space 256

	/* Serial line-discipline buffer (T43): cooked-mode line
	 * assembly, 256 bytes; len/ready scalars live in serial.vl */
	.align 16
	.globl serial_line
serial_line:
	.space 256

	/* Network packet buffers + socket table (T48): tx/rx frames
	 * and 4 sockets x 640 B {state,proto,lport,rip,rport,rxlen,
	 * srcip,srcport,pad.., payload[512] @+64}. Scalars in net.vl */
	.align 16
	.globl net_pkt_tx
net_pkt_tx:
	.space 2048

	.align 16
	.globl net_pkt_rx
net_pkt_rx:
	.space 2048

	.align 16
	.globl net_socks
net_socks:
	.space 2560

	/* PCI INTx stash (T17): 16 x {devkey, pin|(line<<8)} u64 pairs */
	.align 16
	.globl pci_intx_data
pci_intx_data:
	.space 256

	/* PCI MSI/MSI-X cap offsets (T18): 16 x {msi_off, msix_off} */
	.align 16
	.globl pci_cap_data
pci_cap_data:
	.space 256

	/* Heap slab metadata (M4): 4 size classes x 32 bytes (4 u64 slots:
	 * free_head, chunk_size, slab_count, reserved) */
	.align 16
	.globl heap_meta
heap_meta:
	.space 208                    /* + 10 u64 buddy free-list heads (T29) at +128 */

	/* Segregated free-run index (T30): 8192 records x 32B
	 * {base_page, len, next+1, spare} + 9 class heads (u64 each). */
	.align 16
	.globl pmm_runs
pmm_runs:
	.space 262144

	.align 16
	.globl pmm_run_heads
pmm_run_heads:
	.space 72

	/* Pipe pool (T54-pipes): 4 pipes x 4096B ring buffers +
	 * 4 x 64B control {wr_pos, rd_pos, readers, writers,
	 * state}; fds 200+2i (read) / 201+2i (write). */
	.align 16
	.globl pipe_bufs
pipe_bufs:
	.space 16384

	.align 16
	.globl pipe_ctrl
pipe_ctrl:
	.space 256

	/* Per-thread stdio redirection (T54-pipes): 8 threads x
	 * 3 slots (fd 0/1/2) x u64 target fd (0 = none/serial). */
	.align 16
	.globl fd_redir
fd_redir:
	.space 192

	.section .rodata
	.align 8
	.globl isr_stub_table
isr_stub_table:
	.quad isr0
	.quad isr1
	.quad isr2
	.quad isr3
	.quad isr4
	.quad isr5
	.quad isr6
	.quad isr7
	.quad isr8
	.quad isr9
	.quad isr10
	.quad isr11
	.quad isr12
	.quad isr13
	.quad isr14
	.quad isr15
	.quad isr16
	.quad isr17
	.quad isr18
	.quad isr19
	.quad isr20
	.quad isr21
	.quad isr22
	.quad isr23
	.quad isr24
	.quad isr25
	.quad isr26
	.quad isr27
	.quad isr28
	.quad isr29
	.quad isr30
	.quad isr31
	.quad isr32
	.quad isr33
	.quad isr34
	.quad isr35
	.quad isr36
	.quad isr37
	.quad isr38
	.quad isr39
	.quad isr40
	.quad isr41
	.quad isr42
	.quad isr43
	.quad isr44
	.quad isr45
	.quad isr46
	.quad isr47

	.text
	.globl gdt_table_base
	.type gdt_table_base, @function
gdt_table_base:
	movabs $gdt_table, %rax
	ret

	.globl idt_table_base
	.type idt_table_base, @function
idt_table_base:
	movabs $idt_table, %rax
	ret

	.globl tss_base
	.type tss_base, @function
tss_base:
	movabs $tss_struct, %rax
	ret

	.globl isr_stub_table_base
	.type isr_stub_table_base, @function
isr_stub_table_base:
	movabs $isr_stub_table, %rax
	ret

	.globl ist_df_top
	.type ist_df_top, @function
ist_df_top:
	movabs $ist_df_stack_top, %rax
	ret

	.globl ist_pf_top
	.type ist_pf_top, @function
ist_pf_top:
	movabs $ist_pf_stack_top, %rax
	ret

	.globl pmm_bitmap_base
	.type pmm_bitmap_base, @function
pmm_bitmap_base:
	movabs $pmm_bitmap, %rax
	ret

	.globl pmm_runs_base
	.type pmm_runs_base, @function
pmm_runs_base:
	movabs $pmm_runs, %rax
	ret

	.globl pmm_run_heads_base
	.type pmm_run_heads_base, @function
pmm_run_heads_base:
	movabs $pmm_run_heads, %rax
	ret

	.globl heap_meta_base
	.type heap_meta_base, @function
heap_meta_base:
	movabs $heap_meta, %rax
	ret

	.globl vfs_cache_base
	.type vfs_cache_base, @function
vfs_cache_base:
	movabs $vfs_cache, %rax
	ret

	.globl vfs_cache_tags_base
	.type vfs_cache_tags_base, @function
vfs_cache_tags_base:
	movabs $vfs_cache_tags, %rax
	ret

	.globl vfs_cache_use_base
	.type vfs_cache_use_base, @function
vfs_cache_use_base:
	movabs $vfs_cache_use, %rax
	ret

	.globl vfs_sb_base
	.type vfs_sb_base, @function
vfs_sb_base:
	movabs $vfs_sb, %rax
	ret

	.globl vfs_dir_base
	.type vfs_dir_base, @function
vfs_dir_base:
	movabs $vfs_dir, %rax
	ret

	.globl vfs_fds_base
	.type vfs_fds_base, @function
vfs_fds_base:
	movabs $vfs_fds, %rax
	ret

	.globl boot_modules_base
	.type boot_modules_base, @function
boot_modules_base:
	movabs $boot_modules, %rax
	ret

	.globl acpi_data_base
	.type acpi_data_base, @function
acpi_data_base:
	movabs $acpi_data, %rax
	ret

	.globl serial_rx_base
	.type serial_rx_base, @function
serial_rx_base:
	movabs $serial_rx_ring, %rax
	ret

	.globl serial_line_base
	.type serial_line_base, @function
serial_line_base:
	movabs $serial_line, %rax
	ret

	.globl pci_intx_base
	.type pci_intx_base, @function
pci_intx_base:
	movabs $pci_intx_data, %rax
	ret

	.globl net_pkt_tx_base
	.type net_pkt_tx_base, @function
net_pkt_tx_base:
	movabs $net_pkt_tx, %rax
	ret

	.globl net_pkt_rx_base
	.type net_pkt_rx_base, @function
net_pkt_rx_base:
	movabs $net_pkt_rx, %rax
	ret

	.globl net_socks_base
	.type net_socks_base, @function
net_socks_base:
	movabs $net_socks, %rax
	ret

	/* Pipe storage lives in .bss (pipe_bufs/pipe_ctrl above);
	 * only the accessors are here in .text. */
	.globl pipe_bufs_base
	.type pipe_bufs_base, @function
pipe_bufs_base:
	movabs $pipe_bufs, %rax
	ret

	.globl pipe_ctrl_base
	.type pipe_ctrl_base, @function
pipe_ctrl_base:
	movabs $pipe_ctrl, %rax
	ret

	/* fd_redir storage is in .bss; accessor only here. */
	.globl fd_redir_base
	.type fd_redir_base, @function
fd_redir_base:
	movabs $fd_redir, %rax
	ret

	/* COW page refcounts (T54-fork): u16 per physical page,
	 * 4 GiB capacity. 0 = implicit sole owner (pre-fork pages);
	 * fork increments to >=2 for shared pages. */
	.align 16
	.globl cow_refs
cow_refs:
	.space 2097152

	.globl cow_refs_base
	.type cow_refs_base, @function
cow_refs_base:
	movabs $cow_refs, %rax
	ret

	/* Serial log ring (T73): 128 lines x 96 B + current-line
	 * assembly buffer; head/count scalars live in serial.vl */
	.align 16
	.globl log_ring
log_ring:
	.space 12288
	.globl log_line_cur
log_line_cur:
	.space 96

	.globl log_ring_base
	.type log_ring_base, @function
log_ring_base:
	movabs $log_ring, %rax
	ret

	.globl log_line_cur_base
	.type log_line_cur_base, @function
log_line_cur_base:
	movabs $log_line_cur, %rax
	ret

	/* Per-CPU syscall-entry scratch (T54): GS base = slot
	 * lapic_id; fields +0 nr, +8 arg3, +16 rip, +24 rflags,
	 * +32 arg6, +40 ursp, +48 idx. */
	.align 64
	.globl entry_scratch
entry_scratch:
	.space 512                   /* 8 CPUs x 64B (T88) */

	.globl entry_scratch_base
	.type entry_scratch_base, @function
entry_scratch_base:
	movabs $entry_scratch, %rax
	ret


	.globl pci_cap_base
	.type pci_cap_base, @function
pci_cap_base:
	movabs $pci_cap_data, %rax
	ret

	.globl tss1_base
	.type tss1_base, @function
tss1_base:
	movabs $tss1_struct, %rax
	ret

	.globl ist_df_top1
	.type ist_df_top1, @function
ist_df_top1:
	movabs $ist_df_stack1_top, %rax
	ret

	.globl ist_pf_top1
	.type ist_pf_top1, @function
ist_pf_top1:
	movabs $ist_pf_stack1_top, %rax
	ret

	.globl ist_df_top2
	.type ist_df_top2, @function
ist_df_top2:
	movabs $ist_df_stack2_top, %rax
	ret

	.globl ist_pf_top2
	.type ist_pf_top2, @function
ist_pf_top2:
	movabs $ist_pf_stack2_top, %rax
	ret

	.globl ist_df_top3
	.type ist_df_top3, @function
ist_df_top3:
	movabs $ist_df_stack3_top, %rax
	ret

	.globl ist_pf_top3
	.type ist_pf_top3, @function
ist_pf_top3:
	movabs $ist_pf_stack3_top, %rax
	ret

	.globl ist_df_top4
	.type ist_df_top4, @function
ist_df_top4:
	movabs $ist_df_stack4_top, %rax
	ret

	.globl ist_pf_top4
	.type ist_pf_top4, @function
ist_pf_top4:
	movabs $ist_pf_stack4_top, %rax
	ret

	.globl ist_df_top5
	.type ist_df_top5, @function
ist_df_top5:
	movabs $ist_df_stack5_top, %rax
	ret

	.globl ist_pf_top5
	.type ist_pf_top5, @function
ist_pf_top5:
	movabs $ist_pf_stack5_top, %rax
	ret

	.globl ist_df_top6
	.type ist_df_top6, @function
ist_df_top6:
	movabs $ist_df_stack6_top, %rax
	ret

	.globl ist_pf_top6
	.type ist_pf_top6, @function
ist_pf_top6:
	movabs $ist_pf_stack6_top, %rax
	ret

	.globl ist_df_top7
	.type ist_df_top7, @function
ist_df_top7:
	movabs $ist_df_stack7_top, %rax
	ret

	.globl ist_pf_top7
	.type ist_pf_top7, @function
ist_pf_top7:
	movabs $ist_pf_stack7_top, %rax
	ret

	.extern kernel_stack_top
	.globl boot_stack_top
	.type boot_stack_top, @function
boot_stack_top:
	movabs $kernel_stack_top, %rax
	ret

	.globl kernel_end_addr
	.type kernel_end_addr, @function
kernel_end_addr:
	movabs $__kernel_end, %rax
	ret

	.extern page_tables
	.globl page_tables_base
	.type page_tables_base, @function
page_tables_base:
	movabs $page_tables, %rax
	ret

	.section .note.GNU-stack, "", @progbits
