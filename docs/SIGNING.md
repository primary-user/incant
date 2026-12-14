# Signing Incant so permissions survive a rebuild

macOS remembers the Microphone and Accessibility permissions by who signed
the app. A build with no certificate is "ad hoc" signed, and an ad hoc
signature is different every time. So every rebuild looks like a brand new
app, and you have to remove Incant from the Accessibility list and add it
back.

A certificate of your own fixes that. Every build signed with it has the same
identity, and macOS keeps the permissions.

The certificate is self signed. It is free, it stays on your Mac, and it
holds a name and nothing else.

## Make the certificate, once

Double click **Make Signing Certificate.command**, or run:

```
./Tools/make-signing-certificate.sh
```

It creates a certificate called `Incant Signing` and adds it to your login
keychain. macOS may ask for your password.

### Or make it by hand

1. Open **Keychain Access** (in Applications, Utilities).
2. In the menu bar choose **Keychain Access**, then **Certificate Assistant**,
   then **Create a Certificate**.
3. Set Name to `Incant Signing`, Identity Type to **Self Signed Root**, and
   Certificate Type to **Code Signing**.
4. Tick **Let me override defaults** and click Continue. On the screen that
   asks for an Email Address, clear the field. Keep clicking Continue, then
   Create.

Clearing the email matters. The whole certificate is embedded in every app it
signs, so an address left in it ships to everyone who downloads the app.
`package.sh` checks for this and refuses to package if it finds one.

## Build as usual

`build.sh` and `package.sh` look for a certificate called `Incant Signing` and
use it when it is there. Without one they fall back to ad hoc signing and say
so.

The first build after making the certificate:

1. macOS asks whether `codesign` may use the key. Choose **Always Allow**.
2. Grant Accessibility one last time. Open System Settings, Privacy and
   Security, Accessibility, remove Incant with the minus button, and add it
   back.

After that the permission stays across rebuilds.

To use a certificate with another name:

```
INCANT_SIGN_IDENTITY="My Certificate" ./build.sh
```

To force ad hoc signing for one build, name a certificate that does not
exist:

```
INCANT_SIGN_IDENTITY=none ./build.sh
```

## If the build still says "ad hoc"

Check that macOS lists the certificate:

```
security find-identity -p codesigning
```

`Incant Signing` should appear. A note beside it saying it is not trusted is
fine. Signing does not need the certificate to be trusted.

If the build found the certificate and signing still failed, open Keychain
Access, find `Incant Signing`, open Get Info, expand Trust, and set **Code
Signing** to **Always Trust**. Then build again.

## What this does not do

It does not make Gatekeeper trust the app on someone else's Mac. Only a paid
Apple Developer ID and notarization do that. People who download a release
still use **Open Anyway** on first launch.

What it does do for them: every release signed with the same certificate is
the same app as far as macOS is concerned, so their permissions carry over
when they update.

**Keep the certificate.** If you lose it, the next release has a new identity
and everyone has to grant permissions once more. To back it up, export
`Incant Signing` from Keychain Access as a `.p12` file with a password and
store it somewhere safe.

One thing not yet confirmed: whether Open at login accepts a self signed
build on every macOS version. If the switch in Settings reports an error
after you start signing this way, that is the cause.
