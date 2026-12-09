# On-demand model box: copy-paste prompt

Open Claude Code in this repository's folder, fill in the first two lines, and paste into a new chat. It needs no
test history; details of the image and why each preset exists are in `image/README.md`.

The rental ledger lives outside the repo, in `~/.rent-gpu/RENTALS.md` (created from `RENTALS.template.md` on first
use), with each box's SSH known_hosts file in `~/.rent-gpu/known_hosts/`. Nothing about a live box gets committed.

```text
Rent a GPU box in Europe and serve my models for Kilo Code, using my prebuilt image.

Models: <both | qwen38 | inkling | any of qwen38, qwen36, qwen4, inkling>   (default both: Qwen3.8 + Inkling 2 Mini,
QWEN38='Q8' INKLING='Q8' on one 48 GB card; they swap, one is loaded at a time)
Max price: <0.80> $/h all-in. If the best box is under this, rent it without asking; otherwise ask me.

Rules:
- Europe only (UK, NO, CH and IS count). US only if I agree. Never Asia.
- Read ~/.rent-gpu/RENTALS.md first (if missing, create it from RENTALS.template.md in this folder). If a rental
  is active, tell me before renting another.
- Check the balance first (Vast: `vastai show user --raw` credit; RunPod: billing). If it covers less than ~4 h at
  the price, tell me before renting.
- Keep ~/.rent-gpu/RENTALS.md up to date: the active rental, every change, and the final cost. Never write box
  details (IP, ports, host keys) into this repository.
- Keep me posted at each step, and tell me when you need me.
- Vast CLI: always --raw, `destroy instance <id> -y`, `show instances-v1 --limit 25`.

Image: ghcr.io/dennisfederico/llamacpp-qwen38:b12728-v275-cuda13-r4. It downloads the models named in QWEN38 / QWEN36 /
QWEN4 / INKLING and offers only the presets that fit (image/README.md). Hosts need CUDA 13.0+ (driver 580+). Do not use the tag
without a -r suffix: it restarts in a loop on RunPod. The Qwen presets have not been re-measured on this llama.cpp: check the
VRAM after loading them and tell me if it differs from image/README.md.

Box:
- Best: one 48 GB card (RTX PRO 5000 preferred; A40 / A6000 fit but are 2-3x slower), disk 100 GB for two models,
  60 GB for one, 140 GB for three 27B-class models, 160 GB for Qwen3.8 + Qwen4 Q8 + Inkling.
- Qwen4-35B-A3B (QWEN4='Q8', MoE): est. 45 GB at 256K, unmeasured; on a 32 GB card use QWEN4='Q4' (est. 30 GB). Also fine: one 64 GB+ card (RTX PRO 6000). 2x 5090 only without Inkling.
- Inkling 2 Mini alone: one 32 GB card is enough (RTX PRO 4500 or 5090, INKLING='Q8', 29.5 GB measured on the PRO 4500
  at 256K), disk 80 GB; it offers 256K, 352K and 448K there (512K needs 48 GB). It needs a single GPU: no multi-GPU
  boxes for it.
- Fallbacks, Qwen3.8 only and lower quality: one 32 GB 5090 (QWEN38='Q4' -> qwen38-q4-256k), 2x 3090
  (QWEN38='Q6' -> qwen38-q6-256k). Ask me before choosing one of these.

1. Find the best box on both providers.
   - Vast: `vastai search offers 'gpu_ram>=46 num_gpus=1 rentable=true direct_port_count>=1 cuda_vers>=13.0
     reliability>0.97 disk_space>=<disk> geolocation in [<EU countries>,GB,NO,CH,IS]' -o dph_total --raw`
     (and a 64 GB+ search if nothing good). All-in $/h = dph_total + (download GB x inet_down_cost) / 4.
     Downloads: Qwen3.8 Q8 ~33 GB, Qwen3.6 ~30 GB, Qwen4 Q8 ~63 GB (Q4 ~37), Inkling Q8 ~24 GB, plus ~3 GB of image (both: ~60 GB).
   - RunPod: list-gpu-types with include=AVAILABILITY, product=POD, minCudaVersion=13.0; EU data centers only.
     RunPod has no download fees.
   - Prefer faster cards when the price is close (Qwen: PRO 5000 Q8 ~44 t/s, 5090 Q4 ~59 t/s, 2x 3090 ~35 t/s;
     Inkling Q8 on a PRO 4500: 72 t/s at 32-64K context, 48 t/s at 200K+).
   - Show me the top 3 with all-in prices, then rent per the max-price rule. Offer ids change: re-check just before
     renting.
2. Rent it.
   - Vast: `vastai create instance <offer> --image <image> --disk <disk> --ssh --direct --cancel-unavail
     --label qwen-box --onstart-cmd "QWEN38='<Q8 or empty>' QWEN36='<Q8 or empty>' QWEN4='<Q8 or empty>' INKLING='<Q8 or empty>'
     /opt/qwen/start.sh"`.
     SSH key: ~/.ssh/vast-ia.
   - RunPod: create-pod with the image, env QWEN38 / QWEN36 / QWEN4 / INKLING (RunPod drops empty values, and QWEN38 defaults to
     Q8: to leave it out pass one space, QWEN38=' '), port 22/tcp, startSsh, containerDiskInGb 20, and a volume
     disk of the size above mounted at /workspace. SSH key: ~/.ssh/runpod-io.
3. Verify the host key before trusting the box.
   - Compare `ssh-keyscan -t ed25519 -p <direct port> <ip>` with the fingerprint start.sh prints in
     /workspace/start.log (Vast: read it through the proxy, ssh -p <proxy port> root@sshN.vast.ai; RunPod: pod logs).
   - Save the scan as ~/.rent-gpu/known_hosts/<vast|runpod>-<instance id>; from then on use
     StrictHostKeyChecking=yes.
   - If the key's comment is root@buildkitsandbox, stop and tell me: that is the old, insecure image.
4. Wait for /workspace/READY (~5-8 min). If /workspace/FAILED appears, show me the end of start.log.
5. Open the tunnel yourself (in the background):
   `ssh -N -L 127.0.0.1:19091:127.0.0.1:9090 -i <key> -o UserKnownHostsFile=<known_hosts file>
   -o StrictHostKeyChecking=yes -o ServerAliveInterval=30 -p <direct port> root@<ip>`.
   Then send one short request to each model the box offers, and check image input with
   `python scripts/vision.py --base http://127.0.0.1:19091` (a synthetic Unity Game-view screenshot, scored out of 14;
   reading "SCORE 4270" proves the image reached the model). Report each model's score.
6. Hand over:
   - Kilo: base URL http://127.0.0.1:19091/v1, any API key, and the model names with their context windows:
     qwen38-q8-256k 262144 (deeper, slower), qwen36-q8-256k 262144 (fast executor),
     qwen38-q8-512k-q4kv 524288 (only for reading huge inputs, not agentic work), qwen4-q8-256k 262144,
     inkling2-q8-256k 262144, inkling2-q8-352k 360448, inkling2-q8-448k 458752 (no drafter: slower on short
     contexts), inkling2-q8-512k 524288 (48 GB+ only). The contexts above 256K are untested: after the first load of
     each, report its VRAM. Remind me that Kilo needs limit.context (and limit.output, 32768) set for
     every model name in kilo.jsonc, or it overflows instead of compacting.
   - The exact tunnel command for me to run in PowerShell if it drops, with paths written as $HOME\... (PowerShell
     expands it; never hardcode my user folder), e.g. `-i $HOME\.ssh\vast-ia
     -o UserKnownHostsFile=$HOME\.rent-gpu\known_hosts\vast-<id>`.
   - The box's $/h. Record all of it in ~/.rent-gpu/RENTALS.md.
7. Changes (another model, a restart, ...): do them on the same box when possible and record them in
   ~/.rent-gpu/RENTALS.md.
   Switching models in Kilo needs nothing on the box: llama-swap swaps in ~20-30 s.
8. When I say I'm done:
   - Close the tunnel, destroy the box, and confirm by a read that nothing is running on either provider.
   - Report the cost and the remaining balance, move the rental to History in ~/.rent-gpu/RENTALS.md, and delete
     its ~/.rent-gpu/known_hosts/ file.
```

Image details and troubleshooting: `image/README.md`.
