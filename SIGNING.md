# Signing

| Download | Signed by |
|---|---|
| Mac | Apple Developer ID, notarized |
| Microsoft Store | Microsoft |
| Windows `.msi` and `.exe` | Not signed yet |
| Linux | Not signed yet |

Everything below is in place and switched off. Releases are built and published the same way until the values exist.

## Code signing policy

- **What is signed:** only files built from this repository by its [release workflow](.github/workflows/release.yml) on GitHub's own runners, from a version tag.
- **Committer and reviewer:** [Blaine Miller](https://github.com/blaineam). Changes from anyone else are reviewed before they are merged.
- **Approver:** [Blaine Miller](https://github.com/blaineam) approves each release that is signed.
- **Privacy:** This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.

## Windows, with SignPath

The workflow signs through [SignPath](https://signpath.org) when the repository has:

| Kind | Name | Value |
|---|---|---|
| Actions variable | `SIGNPATH_ORGANIZATION_ID` | The organization's id |
| Actions secret | `SIGNPATH_API_TOKEN` | A token of a user who may submit to the policy below |

In SignPath the project is `glint`, the signing policy `release-signing`, and the artifact configuration is [`.signpath/artifact-configuration.xml`](.signpath/artifact-configuration.xml). It signs `Glint.exe` on its own and inside the installer, then the installer. The project has to be linked to SignPath's *GitHub.com* trusted build system.

The release waits up to four hours for the approval in SignPath. If it doesn't come, the Windows files aren't published; run the job again after approving.

To use another service, replace the two SignPath steps in the workflow. They sit between building and checksums and only need to leave signed files in `dist/`.

## Linux, with a GPG key

[`sign.sh`](linux/packaging/sign.sh) signs the `.rpm` files and the checksum list, which covers every Linux file, when the repository has:

| Kind | Name | Value |
|---|---|---|
| Actions secret | `GLINT_GPG_KEY` | An ASCII-armored private key used for nothing else |
| Actions secret | `GLINT_GPG_PASSPHRASE` | Its passphrase |

Make the key on your own computer, keep a backup offline, and never commit it:

```
gpg --quick-generate-key "Glint releases" rsa4096 sign 5y
gpg --armor --export-secret-keys "Glint releases"
```

Once releases are signed, the public key goes into this file as well, so that people don't have to take it from the same place as the download.
