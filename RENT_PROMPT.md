# On-demand model box: copy-paste prompt

Open Claude Code in this repository's folder, fill in the first two lines, and paste into a new chat. It needs no
test history; details of the image and why each preset exists are in `image/README.md`.

The rental ledger lives outside the repo, in `~/.rent-gpu/RENTALS.md` (created from `RENTALS.template.md` on first
use), with each box's SSH known_hosts file in `~/.rent-gpu/known_hosts/`. Nothing about a live box gets committed.

```text
Rent a GPU box in Europe and serve my models for Kilo Code, using my prebuilt image.

Models: <all | any of qwen4, glimmer, inkling>   (default all: Qwen4 + Muse Glimmer 1.5 + Inkling 2 Mini, each at the best
quant up to Q8 that fits the card at 256K; they swap, one is loaded at a time)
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

Image: ghcr.io/dennisfederico/llamacpp-qwen38:b13665-v275-cuda13-r6. It downloads the models named in QWEN4 / GLIMMER /
INKLING (auto = best quant that fits) and offers only the presets that fit (image/README.md). Hosts need CUDA 13.0+ (driver
580+). Its presets were measured on an RTX 5090 (2026-12-23); on a 48 GB card Qwen4 Q8 and Glimmer are unmeasured with this
llama.cpp: check the VRAM after loading each model there and tell me if it differs from image/README.md. If it fails, r5
(same, but Qwen4 Q4 on 32 GB cards) booted fine on a Vast RTX 5090.

Box (one GPU: Inkling cannot be split):
- 48 GB card (RTX PRO 5000 preferred; A6000 fits but is slower): Qwen4 Q8, Glimmer Q8, Inkling Q8. Disk 160 GB for all three.
  An A40 has only 45 GB usable, so Qwen4 drops to Q5 there.
- 32 GB card (RTX 5090 or RTX PRO 4500), cheaper: Glimmer Q8, Inkling Q8, Qwen4 Q5. Disk 130 GB for all three. Glimmer and
  Qwen4 are tight there (0.7-0.9 GB free, measured).
- Smaller disks: Glimmer + Inkling 100 GB, one model 60 GB (Qwen4 Q8: 100 GB).
- Offer me the best of each size and say what the 48 GB card costs extra: it only buys Qwen4 Q8 instead of Q5 and more headroom.

1. Find the best box on both providers.
   - Vast: `vastai search offers 'gpu_ram>=<47 or 31> num_gpus=1 rentable=true direct_port_count>=1 cuda_vers>=13.0
     reliability>0.97 disk_space>=<disk> geolocation in [<EU countries>,GB,NO,CH,IS]' -o dph_total --raw`
     (and a 64 GB+ search if nothing good). All-in $/h = dph_total + (download GB x inet_down_cost) / 4.
     Downloads: Qwen4 Q8 ~63 GB (Q5 ~43), Glimmer ~33 GB, Inkling ~24 GB, plus ~3 GB of image (all: ~123 GB, or ~103 on 32 GB).
   - RunPod: list-gpu-types with include=AVAILABILITY, product=POD, minCudaVersion=13.0; EU data centers only.
     RunPod has no download fees.
   - Prefer faster cards when the price is close (Qwen4 Q8 on an A6000: 137 t/s; Inkling Q8 on a PRO 4500: 72 t/s at 32-64K
     context, 48 t/s at 200K+; on a 5090: Qwen4 Q5 ~300 t/s,
     Inkling Q8 67-170, Glimmer Q8 ~52, 35 at 200K).
   - Show me the top 3 with all-in prices, then rent per the max-price rule. Offer ids change: re-check just before
     renting.
2. Rent it.
   - Vast: `vastai create instance <offer> --image <image> --disk <disk> --ssh --direct --cancel-unavail
     --label model-box --onstart-cmd "QWEN4='<auto or empty>' GLIMMER='<auto or empty>' INKLING='<auto or empty>'
     /opt/qwen/start.sh"`.
     SSH key: ~/.ssh/vast-ia.
   - RunPod: create-pod with the image, env QWEN4 / GLIMMER / INKLING = auto for the wanted ones (leave the others out: once
     one is set, the rest default to none), port 22/tcp, startSsh, containerDiskInGb 20, and a volume
     disk of the size above mounted at /workspace. SSH key: ~/.ssh/runpod-io.
3. Verify the host key before trusting the box.
   - Compare `ssh-keyscan -t ed25519 -p <direct port> <ip>` with the fingerprint start.sh prints in
     /workspace/start.log (Vast: read it through the proxy, ssh -p <proxy port> root@sshN.vast.ai; RunPod: pod logs).
   - Save the scan as ~/.rent-gpu/known_hosts/<vast|runpod>-<instance id>; from then on use
     StrictHostKeyChecking=yes.
   - If the key's comment is root@buildkitsandbox, stop and tell me: that is the old, insecure image.
4. Wait for /workspace/READY (~5-20 min, mostly the download). If /workspace/FAILED appears, show me the end of start.log.
5. Open the tunnel yourself (in the background):
   `ssh -N -L 127.0.0.1:19091:127.0.0.1:9090 -i <key> -o UserKnownHostsFile=<known_hosts file>
   -o StrictHostKeyChecking=yes -o ServerAliveInterval=30 -p <direct port> root@<ip>`.
   Then send one short request to each model the box offers, and check image input with
   `python scripts/vision.py --base http://127.0.0.1:19091` (a synthetic Unity Game-view screenshot, scored out of 14;
   reading "SCORE 4270" proves the image reached the model). Report each model's score.
6. Hand over:
   - Kilo: base URL http://127.0.0.1:19091/v1, any API key, and the model names with their context windows:
     qwen4-q8-256k or qwen4-q5-256k 262144, glimmer15-q8-256k 262144, inkling2-q8-256k 262144, inkling2-q8-352k 360448,
     inkling2-q8-448k 458752 (no drafter: slower on short contexts), inkling2-q8-512k 524288 (48 GB only). 352K and 448K
     load on a 5090 (352K with only 0.4 GB free) but no context above 256K has been filled: after the first load of each, report its VRAM. Remind me that Kilo needs limit.context (and
     limit.output, 32768) set for every model name in kilo.jsonc, or it overflows instead of compacting.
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
