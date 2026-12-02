# Proposal: a vendor-neutral probe schema

Status: proposal for the shared `gpuprobe` package (owned by the intel-xe repository). Nothing
here is edited there; this directory only holds the proposed change and its evidence.

## The problem

`intel-probe-1.schema.json` is Intel-shaped in two places, so a second vendor's document cannot
validate against the shared schema:

| Field | Today | Why it blocks another vendor |
|---|---|---|
| `devices[].ip` | requires `graphics`, `media`, `display` | the three names are the common ones, but nothing says an IP block set is exactly these three |
| `devices[].firmware` | requires `guc`, `huc`, `dmc`, `gsc` | firmware names are the vendor's own: AMD lists whole files (`gc_11_5_0_pfp.bin`, ...), not four named engines |

Everything else (identity, BARs, rebar, link, flags, warnings, `provider`, `tool`) is already
neutral.

## The proposed change

`gpu-probe-1.schema.json` in this directory is the Intel schema with those two fields changed:

- `ip`: an object with at least one property; each value is an `ipversion` (string plus integer
  major, minor, patch). `graphics`, `media` and `display` remain the common names a provider uses
  where the block exists; other names are allowed.
- `firmware`: an object whose values are `firmware_entry` (`directory`, `fatal`, optional
  `authentication`, or null); the keys are the provider's.

No other field changes, and `schema_version` stays 1.0.0 because every document valid under the
Intel schema is valid under the proposal (it only removes requirements). `tests/test-provider.sh`
checks both directions: the AMD provider's document validates, and the Intel DG2 sample from the
shared package still validates, against the proposed schema.

The shared test validator (`intel-xe/tests/validate.py`) only enforces `additionalProperties: false`,
so it passes any entry under the new schema-valued `additionalProperties`. Part of the proposal is a
three-line extension there: when `additionalProperties` is a schema, check each unlisted key against it.
Until then `tests/test-provider.sh` validates each `ip` and `firmware` entry against its definition itself.

## To adopt

1. Replace `docs/schemas/intel-probe-1.schema.json` with the proposed file (renamed
   `gpu-probe-1.schema.json`, `$id` unchanged here) and keep the old name as a copy during one release.
2. Drop `tools/gpuprobe/providers/amd.py`, `data/amd/flags.tsv` and a copy of
   `firmware/devices.manifest` (as `data/amd/devices.manifest`) into the shared package and
   add `from . import amd` to `providers/__init__.py` (the module list is the only place provider
   names appear).
3. Add an `--provider` choice for the AMD tool entry point, as `intel-probe` does for Intel.
