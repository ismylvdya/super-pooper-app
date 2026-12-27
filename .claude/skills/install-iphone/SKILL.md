---
name: install-iphone
description: Install or update SuperPooperApp on the user's iPhone when the user explicitly asks the agent to install it.
---

# Install SuperPooperApp on the iPhone

The owner normally runs the installer and checks the app on the phone. Follow the development workflow in [AGENTS.md](../../../AGENTS.md).

When the owner explicitly asks for installation, run the following from the main clone with the paired iPhone connected by cable:

```sh
scripts/install-iphone.sh
```

The script integrates verified queued commits through local main, looks for one paired iPhone over USB, builds and verifies a signed Release, then installs it via `devicectl`. It tries to refresh provisioning and falls back to the saved profiles when needed.

If the iPhone is missing, ask the owner to connect and unlock it and tap **Trust** if prompted. If the build or installation fails, use the script output to diagnose the failing step. The script is the source of truth for installation behavior.
