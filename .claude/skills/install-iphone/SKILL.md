---
name: install-iphone
description: Install or update SuperPooperApp on the user's iPhone when the user explicitly asks the agent to install it.
---

# Install SuperPooperApp on the iPhone

The owner normally runs the installer and checks the app on the phone. Follow the development workflow in [AGENTS.md](../../../AGENTS.md).

When the owner explicitly asks for installation, run the following from the main clone with the paired iPhone connected over USB or on the same Wi-Fi network as the Mac:

```sh
scripts/install-iphone.sh
```

The script uses the clean, checked-out local main, including commits that have yet to be pushed, looks for one paired iPhone, preferring USB over Wi-Fi, builds and verifies a signed Release, then installs it via `devicectl`. Xcode reuses valid provisioning profiles and can request new ones. Use `--refresh-signing` to force renewal with a fallback to the saved profiles.

If the iPhone is missing, ask the owner to unlock it and connect it over USB or join the same Wi-Fi network as the Mac. Tap **Trust** if prompted. If the build or installation fails, use the script output to diagnose the failing step. The script is the source of truth for installation behavior.
