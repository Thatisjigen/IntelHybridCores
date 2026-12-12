# IntelHybridCores

**Real P-cores and E-cores on Intel macOS (Alder Lake / Raptor Lake)** · [Português](README.pt-BR.md)

Intel macOS never ran on a hybrid Mac, so it treats every core of an Alder Lake or Raptor Lake chip as equal. The kernel
already carries, unused, most of what Apple Silicon uses to tell cores apart; this [Lilu](https://github.com/acidanthera/Lilu)
plugin fills those pieces in.

## What it provides

| What | Result |
|---|---|
| QoS scheduling | Background work (Spotlight, Time Machine, photo analysis) on E-cores, foreground on P-cores |
| `hw.nperflevels` / `hw.perflevel0/1` | `2` / "Performance" and "Efficiency", with real core counts and caches |
| Activity Monitor → CPU History | "Core 1 — Performance" … "Core 13 — Efficiency" |
| P-core HyperThreading | Foreground avoids the sibling of a busy P-core (like Linux ITMT) |
| `hw.physicalcpu` | Real core count (10 instead of 16) and "Hyper-Threading: Enabled" |
| Battery ↔ AC | Mode switches by itself (e.g. 4 on battery, 2 on AC) |
| Package PL1 (optional) | Lifts the BIOS power cap per battery/AC (e.g. 55 W → 157 W on AC, as on Windows) |
| New macOS versions | Kernel offsets read from instruction signatures when the known table no longer matches |

## Results (i5-13450HX, macOS 26.7.2)

Usage per core type, measured with [`tools/cpuuse.c`](tools/cpuuse.c) (100% = one core fully busy), idle Mac on AC:

| Scenario | Without IntelHybridCores (P/E) | Mode 2 (P/E) | Mode 4 (P/E) |
|---|---|---|---|
| 4 background loops | 512% / 30% | 141% / 358% | 95% / 400% |
| 8 background loops | 794% / 147% | 522% / 388% | 95% / 400% |
| 4 foreground + 8 background | 982% / 316% | 912% / 374% | 544% / 400% |
| 1 foreground loop | 194% / 0% | 250% / 2% | 192% / 3% |

Without IntelHybridCores the kernel picks the lowest-numbered idle CPU, which is always a P-core; the E-cores barely work.

Power with 8 background loops for 20 s (CPU package):

| | AC | Battery | Work per joule |
|---|---|---|---|
| Mode 2 | 52 W | 30 W | baseline |
| Mode 4 | 27 W | 18 W | ~30% lower |

Mode 4 halves package power under heavy background load (less heat and fan noise, P-cores free), but background work takes longer and uses slightly more energy overall: Intel E-cores at turbo are not nearly as efficient as Apple's. Idle, both modes are equal (~9.5 W on battery).

## Modes

`sysctl debug.hc_mode=N` changes it live; boot-arg `hcmode=N` sets the boot mode (default **2**).

| Mode | Effect |
|---|---|
| 0 | off |
| 1 | background and maintenance prefer E-cores |
| 2 | 1 + everything else prefers P-cores; background work on a P-core moves when an E-core is idle |
| 3 | 2 + `utility` (downloads, exports) prefers E-cores |
| 4 | 3 + background **only** on E-cores, as on Apple Silicon |

Real-time threads (audio, video) are never touched. A background thread promoted above priority 20 (holding a lock a foreground app waits on) escapes mode 4, so that app does not stall.

## Options

| Boot-arg | Runtime | Default | What |
|---|---|---|---|
| `hcmode=N` | `debug.hc_mode` | 2 | Mode (table above) |
| `hcpower=B,A` | `debug.hc_power` | off | Mode B on battery, A on AC |
| `hcboost=N` | `debug.hc_boost` | off | Mode 4 guard: relax strict mode after N refusals per 100 ms |
| `hcpl1=B,A` | `debug.hc_pl1` | off | Package PL1 in watts on battery/AC (`0` = BIOS, `msr` = copy MSR 0x610) |
| `-hctput` | `debug.hc_tput` | off | Throughput: E-cores before P-core HT siblings |
| `-hcsmtoff` | `debug.hc_smt` | on | HyperThreading awareness |
| `hcperf=N` | `debug.hc_perf` | 2 | Which core totals are fixed |
| `-hcresolve` / `-hcnoresolve` | | auto | Force kernel offsets from signatures / from the table only |
| `-hcoff`, `-hcschedoff`, `-hcperfoff` | | | Everything off / no scheduler / no `hw.perflevel` and labels |

Each option is explained in [docs/DETAILS.md](docs/DETAILS.md).

## Install

1. Lilu 1.6.4 or newer, a hybrid Intel CPU, and **CpuTopologyRebuild disabled or with `ctrsmt=off`** (in its other
   modes the E-cores become SMT siblings and the scheduler part turns itself off, `state 6`).
2. Copy `IntelHybridCores.kext` to `EFI/OC/Kexts` and add it to `Kernel → Add` after Lilu.
3. Reboot and check:

```bash
sysctl debug.hc_selftest debug.hc_stat hw.nperflevels hw.physicalcpu
```

`hc_selftest` should start with `ok`; `hc_stat` with `state 1` (scheduler hooked) and `strict-ok` (mode 4 available).
`sysctl debug.hc_log` shows what was installed and why anything was skipped.

## Compatibility

Checked on macOS **26.7.2 (25G332)** and **26.7.3 (25G342)** with an i5-13450HX (6P + 4E). Reports: i9-13900H
([#1](https://github.com/rodgod-rr/IntelHybridCores/issues/1)), i7-12700F ([#2](https://github.com/rodgod-rr/IntelHybridCores/issues/2)).
On another macOS version the offsets are read from instruction signatures; whatever cannot be resolved unambiguously
stays off. Keep a rescue USB at hand.

## Build

```bash
DEPS=/folder/with/MacKernelSDK+Lilu.kext bash build.sh
```

Binaries in [`dist/`](dist), history in [CHANGELOG.md](CHANGELOG.md), internals in [docs/DETAILS.md](docs/DETAILS.md).

## License and credits

MIT, © 2026 Rodrigo Lacerda Rangel Santos. Uses [Lilu](https://github.com/acidanthera/Lilu) and
[MacKernelSDK](https://github.com/acidanthera/MacKernelSDK). Signature-resolved offsets and the mode 4 guard follow the
[adjirade fork](https://github.com/adjirade/IntelHybridCores); P/E labels without `hw.perflevel1` and `check-layout.py`
come from the [lamjiidii1 fork](https://github.com/lamjiidii1/IntelHybridCores). Not affiliated with Apple or Intel.
