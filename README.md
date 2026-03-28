# Doom Fire Algorithm in pure AVX-512 x86-64 ASM

<img src="./doom-fire-avx512.gif" align="center"></img>

Doom-style procedural fire demo implemented entirely in x86-64 NASM assembly, with the simulation core using AVX-512 saturating subtract. Allegro 5 provides the window and rendering surface.

> [!CAUTION]
>
> For CPUs with support for x86_64 AVX-512 only

## Requirements, Build & Run

```bash
apt install build-essential nasm pkg-config liballegro5-dev
make
make run
```
