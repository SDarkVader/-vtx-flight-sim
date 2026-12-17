# VTX pilot model licence record
Created 17 December 2026 at owner request. Research record, not legal advice. Re-verify exact checkpoint LICENSE at download and before distribution.

## Candidate range
- Qwen3 open-weight family incl Qwen3-4B (Base / Instruct-2507 / Thinking-2507): Apache License 2.0, ungated. Commercial use, modification, fine-tuning, redistribution permitted; no royalty, user/revenue threshold, badge or naming rule.
- Reference checkpoint seen in sources: Qwen/Qwen3-4B-Instruct-2507 revision cdbee75f17c01a7cc42f958dc650907174af0554, non-thinking, 4.0B params. Record actual revision/hash of the copy downloaded.
- Q4_K_M GGUF about 2.50 GB in one mirror listing; 4-bit memory about 3.2 GB.

## Do not use without separate licence
- Qwen2.5-3B / Qwen2.5-3B-Instruct / Qwen2.5-Coder-3B: Qwen Research License, non-commercial only.
- Qwen2.5-72B: Qwen License, 100M MAU threshold + Built with Qwen display for distributed derivative models.
- Any third-party derivative/quantization whose own licence restricts production/redistribution (examples found). Prefer official Qwen weights, quantize/fine-tune in-house.

## Notices to ship (Apache 2.0 section 4)
1. Copy of Apache License 2.0 with the model component (LICENSE file) and accessible in-game credits/notices.
2. Retain copyright/attribution notices from upstream. Boilerplate seen in Qwen licence appendix: "Copyright 2024 Alibaba Cloud" / derivative notices also cite "Copyright 2025 Alibaba Cloud. Licensed under the Apache License, Version 2.0." Copy the exact notice from the downloaded checkpoint; do not rely on this record for the year.
3. Prominent change notice for modified files, e.g. in NOTICE/credits:
   "This product includes a modified version of Qwen3-4B-Instruct-2507 by Alibaba Cloud (Qwen team), licensed under the Apache License, Version 2.0. Modifications by [VTX owner/entity, date]: quantization to GGUF Q4_K_M and fine-tuning on VTX flight telemetry. Original licence: [path/URL]. No endorsement by Alibaba Cloud is implied."
4. If upstream includes a NOTICE file, reproduce its attribution notices in NOTICE file, documentation, or in-game third-party notices display.
5. No trademark grant: describe origin factually, do not brand product as Qwen or imply endorsement.

## Also record/bundle
- Inference runtime licence (e.g. llama.cpp MIT — verify version), tokenizer/config/chat template origin, fine-tuning dataset provenance/licences, Steam/platform AI disclosure check at submission.
- Model component manifest: checkpoint, revision, file hashes, quantization, fine-tune version, licence files included.

## Sources checked 2026-12-17
- BearPlex Qwen3 licence guide; dev.co Qwen3-4B cards; Open Weight Licenses Qwen checkpoint matrix; TokenStrom licence audit 13 Dec 2026; Apache 2.0 section 4 text; Hugging Face derivative listings showing revision and licence.
