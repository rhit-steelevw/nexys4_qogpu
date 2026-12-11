# Firmware commands

Run these PowerShell scripts from any directory:

- setup.ps1: initialize the pinned CPU submodule and select the compiler/build
  tools locally to sw/ada/firmware. Downloads missing cross/build tools via Alire.
- build.ps1: compile startup and Ada, link RV32 ELF, generate the official IMEM
  image, and report executable format and size.
- toolchain.ps1: shared tool discovery; dot-source only.

Alire must already be installed. The native GNAT 16.1.0 host GCC is also used for
the upstream C image generator; it is already installed on this machine.
Compiler binaries live in Alire's cache, not in Git. For full details see
[the firmware README](../../sw/ada/firmware/README.md).
