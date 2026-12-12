# One-time Mac setup (about 5 minutes)

Everything after this builds and tests without interruptions. Run the steps from the
terminal you build from (`mac/scripts/doctor.sh` checks the result).

## 1. Create the signing certificate
macOS ties the audio permission to the app's signature. Ad-hoc signatures change on
every build, so without a stable certificate the permission prompt would return after
each rebuild.

1. Open **Keychain Access** (Spotlight: "Keychain Access").
2. Menu bar: **Keychain Access → Certificate Assistant → Create a Certificate…**
3. Name: `Open Audio Router Local`. Identity Type: **Self-Signed Root**. Certificate Type: **Code Signing**.
4. Click **Create**, then **Done**. It doesn't need to be trusted; `codesign` can use it as is.

## 2. Allow system audio recording
macOS gives this permission to the app a command runs in (its "responsible" app):
usually your terminal app.

1. Run `mac/scripts/doctor.sh`.
2. If macOS asks to let that app record system audio, click **Allow**.
3. No prompt? Open **System Settings → Privacy & Security → Screen & System Audio Recording**,
   find the app under **System Audio Recording Only** and turn it on. If it isn't listed,
   click **+** and pick it.

The installed menu bar app asks for the same permission for itself the first time it routes an app.

## 3. Optional: a virtual audio device
With BlackHole, the tests can prove routing by recording what arrives at the device instead of
relying on meters:

```bash
brew install --cask blackhole-2ch
```

It asks for your password.

## 4. Check
Run `mac/scripts/doctor.sh` again. Every required line should be `OK` and the last line `READY`.
The BlackHole line may say `OPTIONAL-MISSING`.
