`keyring.pem` belongs here: our root certificate, the only one a device trusts for updates. It is not made yet, see [pki/README.md](../../pki/README.md).

`signing-root.pem` is only here during a [change of the root](../../pki/README.md#a-new-root-when-the-old-one-is-lost).

Without `keyring.pem` a release stops at once. Test builds then trust a throwaway certificate, so a device with such a build can't be updated.
