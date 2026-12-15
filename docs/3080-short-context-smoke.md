# PDHyperMix Strata CUDA-to-HIP smoke test: RTX 3080 + dual MI50

Status as of 2026-12-16: prepared only. No build or hardware run has been verified on this target. This is a correctness smoke test, not a performance claim.

## Source pins and scope

- P/D harness: [`MarcoTool/PDHyperMix-Strata-gfx906`](https://github.com/MarcoTool/PDHyperMix-Strata-gfx906), upstream `main` commit [`4ff35625128f8a94884e176c9c54a48fd1ee2f28`](https://github.com/MarcoTool/PDHyperMix-Strata-gfx906/commit/4ff35625128f8a94884e176c9c54a48fd1ee2f28).
- Engine source: [`MarcoTool/Strata`](https://github.com/MarcoTool/Strata/tree/gfx906-ep), `gfx906-ep` commit [`c8db84f46763d8f9b93a4de8135ce308835466d3`](https://github.com/MarcoTool/Strata/commit/c8db84f46763d8f9b93a4de8135ce308835466d3).
- Project deployment guide: https://github.com/MarcoTool/PDHyperMix-Strata-gfx906/blob/main/docs/DEPLOY.md
- Benchmark report: https://github.com/MarcoTool/PDHyperMix-Strata-gfx906/blob/main/docs/BENCHMARKS.md
- Ash's separate draft design: https://github.com/azg-dev/inference/blob/main/docs/swarm-3080-prefill-dual-mi50-decode.md
- MI50 bring-up runbook: https://github.com/azg-dev/Strata/blob/mixed-arena-3080-7900xtx/docs/mi50-gfx906-bringup.md
- Reference model/quant: Qwen3.8-Flash-Next IQ3_S.
- Reference hardware: RTX 3070 16GB for CUDA prefill, two MI50s for HIP decode, same host.
- Smoke target: RTX 3080 10GB for CUDA prefill, two MI50s for HIP decode, same host.

The reference reports a same-host session handoff: CUDA prefill saves KV/recurrent state, then HIP decode restores it from shared RAM. This test checks that behavior. It is not layer-split prefill, does not use Qwen4-35B, and does not establish that the 3080 target works. Reference measurements in the upstream README and benchmark report are author-reported on the reference hardware only.

## Read-only preflight

Run these checks on the intended host only after an authorized access route is available. They do not install or start anything:

```sh
uname -a
nvidia-smi --query-gpu=name,memory.total,driver_version --format=csv
rocminfo | grep -m 2 -E 'Name:.*gfx906|gfx906'
free -h
df -h /dev/shm
df -h /opt
sysctl kernel.numa_balancing
docker ps -a
ss -ltn
```

Confirm the NVIDIA device is the 3080, two `gfx906` MI50s are present, Docker is available, intended model files are already present, and ports 21030, 21061 and 21062 are free. Check existing containers before choosing a `CONTAINER_PREFIX`. Inspect the exact `/dev/shm` capacity and current available memory; do not stop workloads or change mounts to make the checks pass.

The reference IQ3_S expert arena is about 47 GiB and both engines need memory too. The sample config reserves 64 GiB for `/dev/shm` and uses the upstream RAM guard values. If the host cannot satisfy them, stop. Do not resize `/dev/shm` or free RAM as part of this test.

## Configuration for the first smoke

Start from [`scripts/pd.short.env.example`](../scripts/pd.short.env.example), not the 262K defaults in `scripts/pd.env.example`.

- `MAX_CONTEXT=8192` and `KV_RESIDENT=8192` are both set together. `pd_cfg.py` passes both values to both engines from the same `pd.env`, which is required by the session fingerprint.
- `MMPROJ=` keeps this first request text-only; the regular sample file has image input configured.
- `PRE_GPU=0`, `DEC_HIP_DEVICES=0,1`, and `CUDA_ARCHITECTURES=86` are the sample device settings. Verify host numbering before building.
- Keep the same model, quant, Strata commit, KV format and speculative settings on both sides. Build both engine images from the same Strata checkout.
- 8K is an unmeasured starting point, not a compatibility guarantee. If the 3080 runs out of VRAM or either side rejects the session, stop and record the error. Do not silently change quant, model or runtime flags.

## Host-change gates

Do not build or start services until access, the preflight, and approval for the local build/start are in place. The repository has no prebuilt images; `pd_build.sh` compiles CUDA and HIP images and needs disk, memory, and network access for dependencies.

The upstream launcher used fixed container names and force-removed them, and it attempted a host NUMA sysctl change when passwordless sudo was available. This branch changes startup to refuse existing container names, label only its own containers, and leave NUMA balancing unchanged by default. Set `PD_SET_NUMA_BALANCING=1` only after separately approving that host change.

The sample uses a unique prefix, image tags, work directory, shared arena path and session directory. The engine endpoints bind to `127.0.0.1`; keep them local. The data directory is mounted read-only by the engines. Confirm the test ports are free first.

`pd_down.sh` stops only containers with the branch's project label. Do not use `pd_down.sh --free-arena` unless the isolated test arena and slot files have been confirmed to belong only to this test. The option permanently removes those files from `/dev/shm`.

## Minimal run and pass condition

After the above gates:

1. Create an isolated checkout of the pinned Strata source, then verify the head before building:

   ```sh
   git clone https://github.com/MarcoTool/Strata.git /opt/pdhm-smoke/strata-src
   git -C /opt/pdhm-smoke/strata-src checkout c8db84f46763d8f9b93a4de8135ce308835466d3
   git -C /opt/pdhm-smoke/strata-src rev-parse HEAD
   ```

   Do not reuse a checkout with a different commit. Set `STRATA_SRC` in the smoke config to that directory.
2. Use the pinned source commits, prepare `pd.env` from the short-context example, and build the two images on the intended host.
3. Start the engines and router. Send one fixed text prompt of at most 4K input tokens and request a short answer.
4. Save the prefill and decode logs, timings, session file size, reused-token count, GPU memory and host memory. Do not run a second model or benchmark while the shared expert arena is resident.
5. Pass only if the decode log confirms `session restored`, the reused-token count is close to the prompt length (apart from the small expected continuation), and the output is coherent. A response alone is insufficient if the MI50s silently re-prefilled the prompt.
6. Stop the labelled test containers. Leave the arena and session files in place unless their ownership is confirmed and freeing them is separately intended.

A successful smoke would verify this exact pinned build and short request only. Long context, vision, Qwen4, performance, and the separate custom swarm remain unverified.
