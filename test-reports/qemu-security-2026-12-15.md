# Local QEMU advisory check - 2026-12-15

The installed Homebrew QEMU and the observed running ARM64 QEMU process use
11.1.4. No upgrade is needed for the eleven advisories below: their documented
upstream fixes are included in this release. This is a version/advisory assessment,
not an exploit test, proof that no unknown vulnerability exists, or a complete
vulnerability scan of every linked library or guest image.

## Local evidence

- Formula: `/opt/homebrew/Cellar/qemu/11.1.4/.brew/qemu.rb`, upstream 11.1.4 tarball.
- Receipt: `homebrew/core`, installed from a Homebrew bottle.
- Both `qemu-system-x86_64 --version` and the installation identify 11.1.4.
- Running PID 88211 started 2026-12-15 00:14:01; `lsof` identified its executable
  as `/opt/homebrew/Cellar/qemu/11.1.4/bin/qemu-system-aarch64`.
- `codesign --verify --strict --verbose=2` passed for both executables.
  Signature integrity alone does not establish vulnerability status.
- Paths, hashes, and process identity are retained in
  `/private/tmp/morphlex-next-stage-20261215-to_lv4i3/qemu-local.json`.
- The existing VM was not stopped, reconfigured, or used for compiler testing.

[QEMU's official download page](https://www.qemu.org/download/) lists 11.1.4 as
the latest stable release; 11.2.0-rc4 is a release candidate. The upstream-fix
annotations in the linked tracker entries below distinguish upstream fixes
from distribution-specific package revisions.

## Reviewed advisories

| Advisory | Component | Upstream fixed release | Local assessment |
| --- | --- | --- | --- |
| [CVE-2026-50625](https://security-tracker.debian.org/tracker/CVE-2026-50625) | virtio-crypto hot-unplug | 11.1.4 | Fix included in 11.1.4 |
| [CVE-2026-50626](https://security-tracker.debian.org/tracker/CVE-2026-50626) | virtio queue size | 11.1.0 | Fix included in 11.1.4 |
| [CVE-2026-50624](https://security-tracker.debian.org/tracker/CVE-2026-50624) | virtio-rng hot-unplug | 11.1.0 | Fix included in 11.1.4 |
| [CVE-2026-8343](https://security-tracker.debian.org/tracker/CVE-2026-8343) | VNC extended clipboard | 11.0.2 | Fix included in 11.1.4 |
| [CVE-2026-5763](https://security-tracker.debian.org/tracker/CVE-2026-5763) | virtio-scsi buffer | 11.0.0 | Fix included in 11.1.4 |
| [CVE-2026-93834](https://security-tracker.debian.org/tracker/CVE-2026-93834) | 9pfs shared-directory escape | 11.1.2 | Fix included in 11.1.4 |
| [CVE-2026-101291](https://security-tracker.debian.org/tracker/CVE-2026-101291) | WebSocket input growth | 11.1.3 | Fix included in 11.1.4 |
| [CVE-2026-135813](https://security-tracker.debian.org/tracker/CVE-2026-135813) | vhost host-memory over-read | 11.1.0 | Fix included in 11.1.4 |
| [CVE-2026-48004](https://security-tracker.debian.org/tracker/CVE-2026-48004) | virtio-9p directory read | 11.0.2 | Fix included in 11.1.4 |
| [CVE-2026-48915](https://security-tracker.debian.org/tracker/CVE-2026-48915) | UEFI JSON import | 11.0.2 | Fix included in 11.1.4 |
| [CVE-2026-5744](https://security-tracker.debian.org/tracker/CVE-2026-5744) | UEFI PIO write-back | 11.0.0 | Fix included in 11.1.4 |

## Compiler test boundary

The new x86-64 fixture uses a separate QEMU process, TCG, explicit devices,
`-nodefaults`, `-no-user-config`, `-nic none`, and no monitor, VNC, or host-directory
shares. It runs only locally generated assembly fixtures and machine code.
`test/codegen_support.py` rejects versions older than 11.1.4 and unidentified or
prerelease version strings. Future versions and new advisories need a fresh
assessment; a minimum version check cannot prove all future builds are secure.

The broader search also found VNC and other recently published advisories.
This report's individual fixed-version conclusions are limited to the eleven
entries above; it does not assert that every published CVE was audited.
