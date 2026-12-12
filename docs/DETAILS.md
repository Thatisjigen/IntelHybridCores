# IntelHybridCores: details

The full reference behind the [README](../README.md): every option, how to read the counters, the measurements, and how
each part works on the kernel side (useful to port it to another macOS version). Portuguese: [DETALHES.pt-BR.md](DETALHES.pt-BR.md).

## Options in detail

**Battery ↔ AC:** boot-arg `hcpower=B,A` (e.g. `hcpower=4,2`) uses mode B on battery and A on AC; `sysctl debug.hc_power="4,2"` turns it on at runtime and `"0"` off. The mode changes only when the source changes, so a manual `debug.hc_mode` stays until the next plug/unplug. If mode 4 is not available it falls back to 3.

**Package PL1 (optional, off by default; since 0.4.0):** many laptop BIOSes cap the package's long-term power limit (PL1) at the TDP in the MMIO copy of the RAPL limit (`MCHBAR + 0x59A0`), and leave the real limit to the vendor's Windows software (Intel DTT and OEM tools raise it on AC). macOS has none of that, so the CPU stays at the TDP under sustained load (55 W on the i5-13450HX, while Windows runs 157 W on AC). Boot-arg `hcpl1=B,A` sets the MMIO PL1 to B watts on battery and A watts on AC:

| Value | Meaning |
|---|---|
| `N` (10–250) | N watts |
| `0` | leave the BIOS value |
| `msr` | copy the PL1 that the BIOS put in MSR 0x610 (removes only the extra MMIO cap, adds no number of its own) |

Examples: `hcpl1=55,157` (this laptop, matching Windows), `hcpl1=0,msr` (BIOS on battery, MSR value on AC). Without a battery (desktop) the AC value is used. The CPU obeys the **lower** of the MMIO and MSR limits, so raising one alone may change nothing; `sysctl debug.hc_pl1_info` shows both, the effective PL1, the lock bits, the TDP and the configurable-TDP levels. To pick a value, compare with Windows (HWiNFO or ThrottleStop show the PL1 in use on AC). Only the MMIO PL1 is written: never the MSR, PL2, the time windows or a register the BIOS locked (bit 63). The value is re-applied every 5 s if something changes it (sleep/wake). At runtime (root): `sudo sysctl debug.hc_pl1="55,157"` (auto), `="110"` (manual), `="off"` (BIOS value back). **A higher PL1 means more heat:** under full load the CPU may run at its TjMax (100 °C on this chip) and protect itself by throttling, as it does on Windows; use a lower AC value if you prefer it cooler.

**HyperThreading:** on by default; `sysctl debug.hc_smt=0/1` at runtime, boot-arg `-hcsmtoff` at boot.

**Throughput (off by default):** `sysctl debug.hc_tput=1` at runtime, boot-arg `-hctput` at boot. Foreground work takes an idle P-core primary thread first, then an E-core, and only then the HyperThreading sibling of a busy P-core, so heavily threaded batch work (compiles, renders) uses all physical cores: an idle E-core does more work than a P-core sibling that shares execution with its busy twin. A lone thread still gets an idle P-core. Needs HyperThreading handling (`smt` in `hc_stat`). Measured on the i5-13450HX (6P + 4E, mode 2, AC), 10 copies of a fixed CPU loop: short (~10 s) 9.2-10.3 s off vs 8.1-8.5 s on (~15% faster); sustained (~30 s, power/thermal limited) 36.4 s vs 34.1 s on average over 4 rounds (~6% faster, noisy); ~1 min with fans at 100%: 73.3 s vs 72.0 s (within noise). The gain is largest in short bursts, while the CPU still runs above its sustained power limit; once the package is power-limited, which cores run the work matters little on this laptop chip (a desktop part with a higher sustained limit may keep more of it). E-core share of foreground choices 9-13% -> 27-32%. One copy alone: ~30 s 32.4-32.8 s off vs 30.3-33.1 s on; ~1 min 65.4-68.0 s off vs 64.4-71.1 s on (no penalty). Reports from other machines: on an i7-12700F desktop (8P + 4E, [issue #2](https://github.com/rodgod-rr/IntelHybridCores/issues/2)) the E-core share of foreground choices went 5% -> 25%, but an Unreal Engine 5 clean rebuild took the same time (1277.6 s off vs 1276.2 s on, 934 actions, 12 clang workers) and a ShaderCompileWorker build difference disappeared in a same-boot control. On an i9-13900H laptop (6P + 8E, [issue #1](https://github.com/rodgod-rr/IntelHybridCores/issues/1)), 10 or 14 copies of a fixed CPU loop stayed within ±1.5% (run-to-run noise), while one copy alone was ~8% faster with it on in all 3 rounds (7.64 s -> 7.02 s). So far it does **not** speed up saturated builds on any tested chip: whatever the E-cores add is roughly offset by the HyperThreading siblings no longer used. Off by default; leave it off unless your own measurement shows a gain. The choice counters exaggerate how much placement changes; `sysctl debug.hc_stat=N` (see Install) measures it over time.

**Core totals** (`sysctl debug.hc_perf`, boot-arg `hcperf=N`):

| Value | `hw.perflevel` and labels | `hw.physicalcpu(_max)` | `machdep.cpu.core_count` / `cores_per_package` / `logical_per_package` |
|---|---|---|---|
| 0 | kernel's | kernel's | kernel's |
| 1 | fixed | real cores | real cores / threads |
| **2** (default) | fixed | real cores | kernel's |
| 3 | fixed | kernel's | real cores / threads |

The default is 2 because of About This Mac (see Pitfalls).

Other boot-args: `-hcoff` (all off), `-hcschedoff` (no scheduler hooks), `-hcperfoff` (no `hw.perflevel`, totals or labels), `hcpl1=B,A` (package PL1, see above).

## Reading `debug.hc_stat`

`state 1` = scheduler hooked; `strict-ok` = mode 4 available; `smt` = HyperThreading handled; `auto` = battery/AC switching on; `tput` = throughput on. The counters show how many choices went to the requested type (`bg E/P`, `fg P/E`) and, for foreground on P-cores, how many went to a primary thread (`smt prim`), to a secondary whose sibling was idle (`sec-free`) or busy (`sec-cont`). `moved` counts background threads taken off a P-core: always in mode 4, and in modes 2/3 when an E-core is idle, so a large `moved` in mode 2 is expected. The `strict` group only counts in mode 4: `refused` (a P-core refused a background thread from the shared queue) and `swapped` (a background thread was sent to an E-core instead of a P-core). Before 0.3.1, `moved` was printed inside the `strict` group. Writing any value (`sysctl debug.hc_stat=0`) zeroes the counters, to measure a single workload such as one build. These counters count scheduler *choices*, not time: a thread that stays on one core makes few choices and one that keeps being preempted makes many, and every foreground thread of the system counts, so they show the direction of a change rather than how much each core type actually ran. Since 0.3.1, writing a number of seconds (`sysctl debug.hc_stat=120`, max 3600) also zeroes the counters and samples every CPU every 10 ms for that long; `hc_stat` then ends with `occ N smp: P a/b (HT pair c) E d/e, E idle while HT pair busy f%`: the average number of busy physical P-cores out of b, of P-cores with both HyperThreading threads busy, and of busy E-cores out of e, and the share of samples where an E-core sat idle while some P-core ran two threads (`running` while sampling). The sampler's own CPU is counted idle, so with every CPU busy the averages read up to one logical CPU low. Without a number there is no sampling and no periodic wakeup.

## Offsets on another macOS version (0.5.0)

When the 25G332/25G342 instruction bytes are not found, the scheduler and strict-mode offsets are read from the same
instructions, with the struct displacement as a wildcard (approach from the
[adjirade fork](https://github.com/adjirade/IntelHybridCores)). Each field must come out with a single value in a
plausible range across all of its matches; if anything is missing or ambiguous, that part stays off (`state 7`).
`-hcresolve` forces the signature path even when the table matches, `-hcnoresolve` uses the table only.
`sysctl debug.hc_selftest` prints `ok`/`FAIL`, whether each group came from the table (`tab`) or from signatures
(`sig`), and every offset in use. `tools/check-layout.py` checks a kernel binary before an update.

## How it works (and how to port it to another version)

Everything is in [`src/IntelHybridCores.cpp`](../src/IntelHybridCores.cpp). xnu source references: [apple-oss-distributions/xnu](https://github.com/apple-oss-distributions/xnu), tag `xnu-12377.121.6`.

### 1. Core type
CPUID `0x1A` on every CPU (`mp_rendezvous_no_intrs`): `0x40` = Core (P), `0x20` = Atom (E). CPUID `0xB` gives the x2APIC id (physical core) and CPUID `4` the caches and how many CPUs share the L2.

### 2. Scheduler
The Intel scheduler is `dualq`, which uses `choose_processor_smt` (`sched_prim.c`). That function already consults two per-pset masks that are always zero on Intel, because only the ARM performance controller writes them:

- `perfcontrol_cpu_preferred_bitmask` (pset+`0x8a0`): among idle CPUs, try these first;
- `perfcontrol_cpu_migration_bitmask` (pset+`0x8a8`): CPUs to avoid, including the thread's last-CPU hint.

The hook fills both from the thread's effective QoS (`proc_get_effective_thread_policy(thread, TASK_POLICY_QOS)`), calls the original and clears them. It runs under the pset lock, and any value is valid for the kernel. To find the offsets on another version: disassemble `_choose_processor_smt` and look for the idle-CPU mask being `and`ed with `0x8a0(%r13)`, followed by `cpu_preferred_last_chosen` (+`0x10`).

Mode 4 needs two more hooks, because an idle P-core pulls from the shared `dualq` run queue without going through CPU selection:

- **`sched_dualq_choose_thread`**: a P-core refuses a background thread from the queue. The function is static; its address comes from the `_sched_dualq_dispatch` table (+`0x30`), validated by `choose_processor` at +`0x58`.
- **`sched_dualq_thread_avoid_processor`** (+`0xf0`): a background thread already running on a P-core is moved off. The kernel requeues it with `SCHED_REBALANCE`.

### 2b. HyperThreading
The kernel builds its topology from the CPUID "per package" fields (leaves 1 and 4). On hybrid chips they hold the maximum addressable ids (`machdep.cpu.logical_per_package` = `cores_per_package` = 128), so the kernel concludes 1 thread per core: every HT thread becomes its own core, primary of itself (`processor_primary`), and `choose_processor_smt` does not know which CPUs are siblings. That topology is built before any kext loads and is left alone. IntelHybridCores groups the P-cores by the CPUID `0xB` core id (the lowest CPU number of each physical core is the primary) and, for foreground work, removes from the preferred mask and adds to the migration mask every secondary whose sibling is dispatching or running (`processor->state` ≥ 5).

### 3. `hw.perflevel` and totals
`kern_mib.c` already registers `hw.perflevel0` **and** `hw.perflevel1`; they only report "one type" because the Intel machine functions say so. IntelHybridCores replaces the `oid_handler` of those nodes (found from `_sysctl__children`) with one that answers per type. The same way it replaces `hw.physicalcpu(_max)` and `machdep.cpu.core_count` / `cores_per_package` / `logical_per_package`, keeping the original handler (used with `debug.hc_perf=0`).

### 4. Activity Monitor
Activity Monitor reads the IODeviceTree `cpus` service and, on each child, `cluster-type` (data `"P"`/`"E"`; byte `'E'` = Efficiency, `'P'` = Performance, `'M'` = a third type) and `logical-cpu-id`. Then it **sorts all children by `logical-cpu-id`**. On a PC the children are the ACPI processors (`C000@0`, `C00C@38`… the unit address is the x2APIC id), and ACPI usually declares more processors than exist; the unused ones get ids 64+ so they sort last.

### 5. Battery ↔ AC
The battery service (`IOPMPowerSource`, e.g. `AppleSmartBattery`) is published once at boot: the publish notification does **not** fire again on plug/unplug. IntelHybridCores keeps the service and reads `ExternalConnected` every 5 s (`thread_call`).

### 6. Package PL1
The MMIO RAPL limit is at `MCHBAR + 0x59A0` (PL1 in bits 14:0 with enable bit 15, PL2 in the high dword, lock in bit 63), with the TDP at `+0x5930`; the power unit comes from MSR 0x606 (1/8 W here). MCHBAR is the host bridge (PCI 0:0.0) config `0x48/0x4C`. The page is mapped with `IOMemoryDescriptor::withPhysicalAddress`, looked up lazily from the 5 s timer (PCI is not published yet when Lilu loads the plugin). Only on GenuineIntel CPUs; the PL1 part works on non-hybrid CPUs too.

### Pitfalls (each one cost a panic or a failed test)

- **About This Mac picks the CPU name from `machdep.cpu.core_count`.** It combines the SMBIOS processor type with that total and looks it up in a table of CPUs Apple shipped. With 16 "cores" nothing matches and it shows the real CPUID name; with type `0x0F01` (Xeon W, common in OpenCore configs) and 10 cores it matches the iMac Pro's "Xeon W 10-Core". That is why the default (`hc_perf=2`) fixes `hw.physicalcpu`, which programs use, and leaves the kernel's `machdep.cpu.core_count`. Setting `ProcessorType` to a Core i5 code on a MacBookPro16,1 SMBIOS (a model that only had i7/i9) gives an "unknown" CPU.

- **The Tahoe kernel is built with LTO.** `ml_get_cpu_types`, `ml_get_cpu_number_type` and friends were folded into `sysctl_hw_generic` as constants: hooking those functions changes nothing. Hence the sysctl handler swap.
- **Static sysctls live in `__DATA_CONST`**, read-only after boot: writing `oid_handler` directly **panics**. Write through Lilu's `MachInfo::setKernelWriting`.
- **Unused arguments are not passed.** `thread_select` calls `choose_thread` with only `(processor, priority)` because the original ignores the rest; the third argument (`prev`) is garbage.
- **Refusing a thread needs `must_idle`.** If `choose_thread` returns nothing while the queue is non-empty, `thread_select` loops forever. Set `processor->must_idle` (+`0x71`), the same exit the kernel uses for NO_SMT threads.
- **Functions starting with a relative jump** (`ml_cpu_get_info_type`, `ml_cpu_cache_sharing`, `ml_get_cpu_number_type`) do not work with Lilu's trampoline.
- **A physical address is not a virtual one.** Mapping MCHBAR with `IOMemoryDescriptor::withAddressRange(pa, ..., kernel_task)` treats it as a kernel virtual address and panics on the first read; use `withPhysicalAddress`.
- **In zsh, `log` is a builtin.** To read the system log, use `/usr/bin/log show`.
- Logs from kexts injected by OpenCore often do not reach `log show`; IntelHybridCores keeps its last messages in `sysctl debug.hc_log`.
