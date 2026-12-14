# NextGen Universal Local Lab Student Installer v392.37

## BIOS Kickstart validation correction

- Corrects the BIOS GRUB Kickstart source: `/ks.cfg` is supplied by VirtualBox auxiliary VISO, so Anaconda is instructed to locate it with `inst.ks=cdrom:/ks.cfg` rather than searching for it on the original Rocky ISO label.
- Uses text installer mode and `nomodeset` to avoid relying on graphical mode during first boot.
- Validates that the auxiliary VISO manifest contains both the BIOS GRUB override and the generated Kickstart mapping.
- Requires the auxiliary VISO to appear in the VM's actual storage attachments before boot; a missing VISO now fails early with a specific diagnostic instead of leaving a black VM console waiting for SSH.
- Retains v392.36 SATA detection improvements, BIOS boot order, and existing-VDI/SSH-key preservation behavior.

## Validation

The package was checked for ZIP integrity and source-level assertions for the Kickstart URL, VISO mappings, attached auxiliary media guard, and runner version. It has not been executed on the user's Windows/VirtualBox host; runtime installation and SSH validation remain required.
