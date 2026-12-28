# Documentation

| Document | What it covers |
|---|---|
| [plan.md](plan.md) | The plan for the Radeon 890M (Strix Point) port: hardware, risks, work packages, test path |
| [base-update.md](base-update.md) | Moving the drm-kmod pin to drm_v6.12.110_2 and building the Strix IP blocks on amd64 and arm64 |
| [backports.md](backports.md) | The delta from 6.12.110 to 6.14 and current upstream, the backport candidates and the base decision |
| [licence-audit.md](licence-audit.md) | The licence header of every source file read for the backport list |
| [test-boot-rx7600.md](test-boot-rx7600.md) | The one-shot test boot plan for the RX 7600 on the arm64 test host, made on one commit of the test-boot kit (`rx7600-boot/make-kit.sh`, the payload `rx7600-boot/strix-protected`): the devd event, the boot-done mark, the rc script and a repair, the rows that count as passed, the rollback (prepared, not run) |
| [power.md](power.md) | Power-save design and test matrix for every power mode |
| [navi44-delta.md](navi44-delta.md) | RX 9060 XT IP support, firmware and stable fixes against the pinned build |
| [test-boot-navi44.md](test-boot-navi44.md) | Operator checklist for one protected RX 9060 XT load |
| [build-evidence/](build-evidence/) | Build summaries and scoped-delta logs behind the two documents above |

The user-facing overview is [../README.md](../README.md), the command reference is `man strix-amdgpu` (`../man/strix-amdgpu.8`), the patches are in [../overlay/README.md](../overlay/README.md), and the helper scripts are described in [../tools/README.md](../tools/README.md).

Boot-testing this package on a real machine is done by the separate `testboot` kit (cloudbsdai/testboot, payload `strix`); nothing of it is kept here.
