# IntelHybridCores

**Núcleos P e E de verdade no macOS Intel (Alder Lake / Raptor Lake)** · [English](README.md)

O macOS para Intel nunca rodou num Mac híbrido, então trata todos os núcleos de um Alder Lake ou Raptor Lake como iguais.
O kernel já carrega, sem uso, quase tudo que o Apple Silicon usa para separar os núcleos; este plugin do
[Lilu](https://github.com/acidanthera/Lilu) preenche essas peças.

## O que faz

| O quê | Como fica |
|---|---|
| Escalonamento por QoS | Fundo (Spotlight, Time Machine, análise de fotos) nos núcleos E, primeiro plano nos P |
| `hw.nperflevels` / `hw.perflevel0/1` | `2` / "Performance" e "Efficiency", com núcleos e caches reais |
| Monitor de Atividade → Histórico da CPU | "Núcleo 1 — Desempenho" … "Núcleo 13 — Eficiência" |
| HyperThreading dos núcleos P | Primeiro plano evita a irmã de um núcleo P ocupado (como o ITMT do Linux) |
| `hw.physicalcpu` | Número real de núcleos (10 em vez de 16) e "Hyper-Threading: Ativado" |
| Bateria ↔ tomada | O modo troca sozinho (ex.: 4 na bateria, 2 na tomada) |
| PL1 do pacote (opcional) | Tira o limite de potência do BIOS por bateria/tomada (ex.: 55 W → 157 W na tomada, como no Windows) |
| Versões novas do macOS | Offsets do kernel lidos das assinaturas das instruções quando a tabela conhecida não bate |

## Resultados (i5-13450HX, macOS 26.7.2)

Uso por tipo de núcleo, medido com [`tools/cpuuse.c`](tools/cpuuse.c) (100% = um núcleo inteiro ocupado), Mac parado na tomada:

| Cenário | Sem IntelHybridCores (P/E) | Modo 2 (P/E) | Modo 4 (P/E) |
|---|---|---|---|
| 4 laços de fundo | 512% / 30% | 141% / 358% | 95% / 400% |
| 8 laços de fundo | 794% / 147% | 522% / 388% | 95% / 400% |
| 4 de primeiro plano + 8 de fundo | 982% / 316% | 912% / 374% | 544% / 400% |
| 1 laço de primeiro plano | 194% / 0% | 250% / 2% | 192% / 3% |

Sem o IntelHybridCores, o kernel escolhe o CPU livre de menor número, que é sempre um P; os núcleos E quase não trabalham.

Consumo com 8 laços de fundo por 20 s (potência do pacote da CPU):

| | Tomada | Bateria | Trabalho por joule |
|---|---|---|---|
| Modo 2 | 52 W | 30 W | referência |
| Modo 4 | 27 W | 18 W | ~30% menor |

O modo 4 corta a potência pela metade quando há fundo pesado (menos calor e ventoinha, núcleos P livres), mas o fundo demora mais e gasta um pouco mais de energia no total: os núcleos E do Intel em turbo não são tão mais eficientes quanto os do Apple Silicon. Parado, os dois modos ficam iguais (~9,5 W na bateria).

## Modos

`sysctl debug.hc_mode=N` muda na hora; o boot-arg `hcmode=N` define o modo do boot (padrão **2**).

| Modo | Efeito |
|---|---|
| 0 | desligado |
| 1 | fundo e manutenção preferem os núcleos E |
| 2 | 1 + todo o resto prefere os P; fundo que estiver num P migra quando há um E livre |
| 3 | 2 + `utility` (downloads, exportações) prefere os E |
| 4 | 3 + fundo **só** nos E, como no Apple Silicon |

Threads de tempo real (áudio, vídeo) nunca são mexidas. Uma tarefa de fundo promovida acima da prioridade 20 (segurando uma trava de um app em primeiro plano) escapa do modo 4, para não travar esse app.

## Opções

| Boot-arg | Na hora | Padrão | O quê |
|---|---|---|---|
| `hcmode=N` | `debug.hc_mode` | 2 | Modo (tabela acima) |
| `hcpower=B,T` | `debug.hc_power` | desligado | Modo B na bateria, T na tomada |
| `hcboost=N` | `debug.hc_boost` | desligado | Proteção do modo 4: afrouxa o modo estrito depois de N recusas em 100 ms |
| `hcpl1=B,T` | `debug.hc_pl1` | desligado | PL1 do pacote em watts na bateria/tomada (`0` = BIOS, `msr` = copia o MSR 0x610) |
| `-hctput` | `debug.hc_tput` | desligado | Throughput: núcleos E antes das irmãs HT dos P |
| `-hcsmtoff` | `debug.hc_smt` | ligado | Cuidado com o HyperThreading |
| `hcperf=N` | `debug.hc_perf` | 2 | Quais totais de núcleos são corrigidos |
| `-hcresolve` / `-hcnoresolve` | | automático | Força os offsets pelas assinaturas / só pela tabela |
| `-hcoff`, `-hcschedoff`, `-hcperfoff` | | | Tudo desligado / sem escalonador / sem `hw.perflevel` e rótulos |

Cada opção está explicada em [docs/DETALHES.pt-BR.md](docs/DETALHES.pt-BR.md).

## Instalação

1. Lilu 1.6.4 ou mais novo, um processador Intel híbrido e o **CpuTopologyRebuild desligado ou com `ctrsmt=off`** (nos
   outros modos dele os núcleos E viram irmãos SMT e a parte do escalonador se desliga, `state 6`).
2. Copie o `IntelHybridCores.kext` para `EFI/OC/Kexts` e adicione em `Kernel → Add` depois do Lilu.
3. Reinicie e confira:

```bash
sysctl debug.hc_selftest debug.hc_stat hw.nperflevels hw.physicalcpu
```

O `hc_selftest` deve começar com `ok`; o `hc_stat`, com `state 1` (escalonador instalado) e `strict-ok` (modo 4
disponível). O `sysctl debug.hc_log` mostra o que foi instalado e por que algo ficou de fora.

## Compatibilidade

Conferido no macOS **26.7.2 (25G332)** e **26.7.3 (25G342)** com um i5-13450HX (6P + 4E). Relatos: i9-13900H
([#1](https://github.com/rodgod-rr/IntelHybridCores/issues/1)), i7-12700F ([#2](https://github.com/rodgod-rr/IntelHybridCores/issues/2)).
Em outra versão do macOS os offsets são lidos das assinaturas das instruções; o que não se resolver sem ambiguidade
fica desligado. Tenha um pendrive de socorro à mão.

## Compilar

```bash
DEPS=/pasta/com/MacKernelSDK+Lilu.kext bash build.sh
```

Binários em [`dist/`](dist), histórico no [CHANGELOG.md](CHANGELOG.md), funcionamento interno em [docs/DETALHES.pt-BR.md](docs/DETALHES.pt-BR.md).

## Licença e créditos

MIT, © 2026 Rodrigo Lacerda Rangel Santos. Usa o [Lilu](https://github.com/acidanthera/Lilu) e o
[MacKernelSDK](https://github.com/acidanthera/MacKernelSDK). Os offsets por assinatura e a proteção do modo 4 seguem o
[fork do adjirade](https://github.com/adjirade/IntelHybridCores); os rótulos P/E sem `hw.perflevel1` e o
`check-layout.py` vêm do [fork do lamjiidii1](https://github.com/lamjiidii1/IntelHybridCores). Sem vínculo com a Apple ou a Intel.
