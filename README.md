## Install from PowerShell

Download the installer:

```powershell
Invoke-WebRequest -Uri https://raw.githubusercontent.com/clarson/amazon-linux-wsl/main/install.ps1 -OutFile .\install.ps1
```

Install the latest stable AL2023 release (the default):

```powershell
.\install.ps1
```

To install AL2027 instead:

```powershell
.\install.ps1 -Distro AL2027
```

The installer selects the newest stable release of the chosen distro. If no
stable release exists, it uses the newest preview and displays a warning.
AL2027 is currently a preview; it can be installed once an AL2027 release is
published in this repository. A stable release is automatically preferred when
one becomes available. The installer uses the GitHub releases API, which can
rate-limit unauthenticated requests.

The WSL distribution name defaults to the chosen distro (`AL2023` or
`AL2027`). Specify a different name or WSL version if needed:

```powershell
.\install.ps1 -Distro AL2027 -DistroName MyAmazonLinux -WslVersion 2
```

WSL 2 is the default. On ARM64, `-WslVersion 1` is allowed, but the installer
warns before running the WSL installation that WSL 1 may not expose the CPU
features required by Amazon Linux's glibc. If installation or startup fails
with a CPU-feature error, use WSL 2 instead (`-WslVersion 2`).

The installer downloads the architecture-specific image into a temporary file
and removes it after installation. It will not overwrite an existing WSL
distribution with the same name. After installing, it starts a first-run
session. If that session exits with a nonzero code, the installer reports it
separately: the distribution is already installed, but setup may be
incomplete or the code may come from a command run in the session.

## Tests

Run `powershell -NoProfile -File .\tests\install.tests.ps1` to exercise release
selection and installation handling without downloading or installing a distro.

## See also

* [How to build these WSL files](https://github.com/clarson/amazon-linux-wsl-builder)
* [AWS icons](https://awsicons.dev/) (source of `ec2icon.svg`)
* [Building WSL distributions](https://learn.microsoft.com/en-us/windows/wsl/build-custom-distro)
* [AL2023 images](https://cdn.amazonlinux.com/al2023/os-images/latest/)
* [AL2027 images](https://cdn-al2027.amazonlinux.com/os-images/latest/)
