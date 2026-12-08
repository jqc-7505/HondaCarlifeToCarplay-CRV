# Local identity files

This directory intentionally does not contain the CarPlay local identity used by the
device build. Follow `ThirdParty/CarWithin/SOURCE-BUILD.md` to prepare:

- `certificate.p7b`
- `leaf.cer`
- `private.x963`

These are personal signing/identity materials. Do not commit them to a public repository.
The rest of the app can be built and unit-tested without them; the local CarPlay receiver
needs the files at runtime.
