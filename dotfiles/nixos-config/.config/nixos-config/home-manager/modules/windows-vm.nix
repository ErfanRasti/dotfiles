# Windows 11 VM with WinApps: Windows apps open as normal Linux windows.
#
# First-time setup
#   1. `rebuild` (host/modules/virtualization.nix) and `hms` (this file), then log out
#      and back in so the libvirtd, libvirt and kvm groups apply.
#   2. Download a Windows 11 ISO from https://www.microsoft.com/software-download/windows11
#   3. win11-bootstrap ~/Downloads/Win11_*.iso
#      Asks for a Windows username and password, then installs Windows unattended
#      (20 to 40 minutes, a few reboots). Keep the ISO in place until it finishes.
#      Optional env vars: WIN11_VCPUS, WIN11_RAM_GIB (RAM it starts with, default 4),
#      WIN11_MAX_RAM_GIB (ceiling, default half the host's RAM, 8 to 16),
#      WIN11_DISK_SIZE (default 80G), WIN11_VM_NAME (default RDPWindows),
#      WIN11_LANG (default en-US, must match the ISO's language).
#      To watch the install:
#        virt-manager --show-domain-console RDPWindows
#   4. Once Windows reaches the desktop:
#        sudo rm /var/lib/libvirt/images/win11-unattend.iso   # holds the password in plain text
#        winapps-setup --user                                  # makes launchers for Windows apps
#
# Daily use
#   - Open Windows apps from the app launcher. The VM starts on its own and
#     pauses after 5 minutes with no Windows app open.
#   - winapps windows               full Windows desktop, e.g. to install software;
#                                   run `winapps-setup --user` again afterwards
#   - winapps manual "C:\path\app.exe"   run a program that has no launcher
#   - Your Linux home folder is \\tsclient\home inside Windows.
#   - More RAM for a heavy app, live:  virsh setmem RDPWindows 8G --live
#     Back to normal:                  virsh setmem RDPWindows 4G --live
#     (add --config to keep it after the VM restarts)
#
# Stop the VM normally (save your work in Windows apps first). The app launcher has
# "Windows: Shut down" and "Windows: Hibernate" entries that run the same commands.
#   virsh resume RDPWindows       only if it's paused; a paused VM ignores shutdown
#   virsh shutdown RDPWindows     Windows shuts down like from its Start menu
#   virsh list --all              shows "shut off" once it's done
#   Or hibernate it instead; this frees its RAM and the next app resumes it quickly:
#   virsh managedsave RDPWindows
#   (virsh destroy is the force-off, like pulling the plug; you don't need it.)
#
# Start over
#   virsh destroy RDPWindows
#   virsh undefine --nvram RDPWindows
#   sudo rm /var/lib/libvirt/images/RDPWindows.qcow2
#   rm ~/.config/winapps/winapps.conf
{
  inputs,
  lib,
  pkgs,
  system,
  username,
  ...
}:
let
  winapps = inputs.winapps.packages.${system}.winapps;

  # Launcher icons: four Windows-blue panes with a badge, a power symbol (shut down)
  # or a moon (hibernate).
  icon =
    name: color: glyph:
    pkgs.writeText "windows-vm-${name}.svg" ''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><g fill="#0078d4"><rect x="4" y="4" width="25" height="25" rx="3"/><rect x="33" y="4" width="25" height="25" rx="3"/><rect x="4" y="33" width="25" height="25" rx="3"/><rect x="33" y="33" width="25" height="25" rx="3"/></g><circle cx="45" cy="45" r="17" fill="${color}" stroke="#fff" stroke-width="3"/>${glyph}</svg>'';
  shutdownIcon = icon "shutdown" "#e81123" ''<g fill="none" stroke="#fff" stroke-width="3.5" stroke-linecap="round"><path d="M39.5 40.5a8 8 0 1 0 11 0"/><path d="M45 35.5v9"/></g>'';
  hibernateIcon = icon "hibernate" "#5b4bd6" ''<path d="M48 35a10 10 0 1 0 6 17a8 8 0 0 1 -6 -17z" fill="#fff"/>'';

  # Stops the VM from the launcher and shows virsh's answer (or its error) as a notification.
  # A paused VM ignores shutdown, so it is resumed first. --running makes a hibernated
  # VM come back running rather than paused.
  stopVm = pkgs.writeShellScript "windows-vm-stop" ''
    virsh=${pkgs.libvirt}/bin/virsh
    if [ "$1" = hibernate ]; then
      msg="$($virsh managedsave --running RDPWindows 2>&1)"
      icon=${hibernateIcon}
    else
      $virsh resume RDPWindows >/dev/null 2>&1
      msg="$($virsh shutdown RDPWindows 2>&1)"
      icon=${shutdownIcon}
    fi
    ${pkgs.libnotify}/bin/notify-send -i "$icon" Windows "$msg"
  '';

  # Creates a tuned Windows 11 VM with an unattended install, then writes the WinApps config.
  # The Windows password is asked at run time, so it never lands in git or the Nix store.
  win11Bootstrap = pkgs.writeShellApplication {
    name = "win11-bootstrap";
    runtimeInputs = with pkgs; [
      cdrtools
      jq
      libvirt
      qemu_kvm
    ];
    text = ''
      if [ ! -f "''${1:-}" ]; then
        echo "Usage: win11-bootstrap /path/to/Win11.iso"
        echo "Optional env vars: WIN11_VM_NAME, WIN11_VCPUS, WIN11_RAM_GIB, WIN11_MAX_RAM_GIB, WIN11_DISK_SIZE, WIN11_LANG"
        exit 1
      fi
      win_iso="$(realpath "$1")"
      vm_name="''${WIN11_VM_NAME:-RDPWindows}"
      disk_size="''${WIN11_DISK_SIZE:-80G}"
      lang="''${WIN11_LANG:-en-US}"
      images_dir=/var/lib/libvirt/images
      unattend_iso="$images_dir/win11-unattend.iso"
      disk_path="$images_dir/$vm_name.qcow2"
      winapps_conf="''${XDG_CONFIG_HOME:-$HOME/.config}/winapps/winapps.conf"

      # Half the host's threads (4 to 12). Windows 11 idles at about 3 GiB, so it starts
      # with 4 GiB; the balloon can grow it live up to half the host's RAM (8 to 16 GiB).
      vcpus="''${WIN11_VCPUS:-$(( n = $(nproc) / 2, n < 4 ? 4 : n > 12 ? 12 : n ))}"
      read -r _ mem_kib _ < /proc/meminfo
      max_ram_gib="''${WIN11_MAX_RAM_GIB:-$(( n = mem_kib >> 21, n < 8 ? 8 : n > 16 ? 16 : n ))}"
      ram_gib="''${WIN11_RAM_GIB:-4}"
      echo "VM $vm_name: $vcpus vCPUs, ''${ram_gib} GiB RAM (up to $max_ram_gib), $disk_size disk"

      if virsh dominfo "$vm_name" >/dev/null 2>&1; then
        echo "VM '$vm_name' already exists. To recreate it, first run:"
        echo "  virsh undefine --nvram '$vm_name'"
        exit 1
      fi

      read -r -p "Windows username [${username}]: " win_user
      win_user="''${win_user:-${username}}"
      read -r -s -p "Windows password (RDP needs one): " win_pass
      echo
      read -r -s -p "Confirm password: " win_pass2
      echo
      if [ -z "$win_pass" ] || [ "$win_pass" != "$win_pass2" ]; then
        echo "The password is empty or the two entries differ."
        exit 1
      fi

      # Escape the credentials for XML and for the shell-sourced WinApps config.
      win_user_xml="$(printf '%s' "$win_user" | jq -Rrs '@html')"
      win_pass_xml="$(printf '%s' "$win_pass" | jq -Rrs '@html')"
      win_user_sh="$(printf '%s' "$win_user" | jq -Rrs '@sh')"
      win_pass_sh="$(printf '%s' "$win_pass" | jq -Rrs '@sh')"
      # Single-quoted PowerShell literal, XML-escaped since it sits inside autounattend.xml.
      ps_user="$(printf '%s' "$win_user" | jq -Rrs '"\u0027" + gsub("\u0027"; "\u0027\u0027") + "\u0027" | @html')"

      tmp_dir="$(mktemp -d)"
      trap 'rm -rf "$tmp_dir"' EXIT
      mkdir "$tmp_dir/unattend"
      # WinApps' registry file: lets RemoteApp start any program, enables RDP, ends auto-logon.
      cp ${inputs.winapps}/oem/RDPApps.reg "$tmp_dir/unattend/"

      # The language must match the ISO's (WIN11_LANG). Setup finds the virtio-scsi disk driver on whichever CD letter the virtio ISO gets.
      # On first logon: merge RDPApps.reg, open RDP in the firewall, keep the VM awake,
      # install the rest of the VirtIO drivers.
      cat > "$tmp_dir/unattend/autounattend.xml" <<EOF
      <?xml version="1.0" encoding="utf-8"?>
      <unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
        <settings pass="windowsPE">
          <component name="Microsoft-Windows-International-Core-WinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <SetupUILanguage><UILanguage>$lang</UILanguage></SetupUILanguage>
            <InputLocale>$lang</InputLocale>
            <SystemLocale>$lang</SystemLocale>
            <UILanguage>$lang</UILanguage>
            <UserLocale>$lang</UserLocale>
          </component>
          <component name="Microsoft-Windows-PnpCustomizationsWinPE" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <DriverPaths>
              <PathAndCredentials wcm:action="add" wcm:keyValue="1"><Path>D:\vioscsi\w11\amd64</Path></PathAndCredentials>
              <PathAndCredentials wcm:action="add" wcm:keyValue="2"><Path>E:\vioscsi\w11\amd64</Path></PathAndCredentials>
              <PathAndCredentials wcm:action="add" wcm:keyValue="3"><Path>F:\vioscsi\w11\amd64</Path></PathAndCredentials>
            </DriverPaths>
          </component>
          <component name="Microsoft-Windows-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <DiskConfiguration>
              <Disk wcm:action="add">
                <DiskID>0</DiskID>
                <WillWipeDisk>true</WillWipeDisk>
                <CreatePartitions>
                  <CreatePartition wcm:action="add"><Order>1</Order><Type>EFI</Type><Size>260</Size></CreatePartition>
                  <CreatePartition wcm:action="add"><Order>2</Order><Type>MSR</Type><Size>128</Size></CreatePartition>
                  <CreatePartition wcm:action="add"><Order>3</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
                </CreatePartitions>
                <ModifyPartitions>
                  <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>FAT32</Format><Label>System</Label></ModifyPartition>
                  <ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>2</PartitionID></ModifyPartition>
                  <ModifyPartition wcm:action="add"><Order>3</Order><PartitionID>3</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition>
                </ModifyPartitions>
              </Disk>
            </DiskConfiguration>
            <ImageInstall>
              <OSImage>
                <InstallTo><DiskID>0</DiskID><PartitionID>3</PartitionID></InstallTo>
              </OSImage>
            </ImageInstall>
            <UserData>
              <AcceptEula>true</AcceptEula>
              <!-- Microsoft's public generic key for Windows 11 Pro: installs, doesn't activate. -->
              <ProductKey><Key>VK7JG-NPHTM-C97JM-9MPGT-3V66T</Key></ProductKey>
            </UserData>
          </component>
        </settings>
        <settings pass="specialize">
          <component name="Microsoft-Windows-Deployment" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <RunSynchronous>
              <RunSynchronousCommand wcm:action="add">
                <Order>1</Order>
                <Path>reg add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE /v BypassNRO /t REG_DWORD /d 1 /f</Path>
              </RunSynchronousCommand>
            </RunSynchronous>
          </component>
        </settings>
        <settings pass="oobeSystem">
          <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
            <OOBE>
              <HideEULAPage>true</HideEULAPage>
              <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
              <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
              <ProtectYourPC>3</ProtectYourPC>
            </OOBE>
            <UserAccounts>
              <LocalAccounts>
                <LocalAccount wcm:action="add">
                  <Name>''${win_user_xml}</Name>
                  <Group>Administrators</Group>
                  <Password><Value>''${win_pass_xml}</Value><PlainText>true</PlainText></Password>
                </LocalAccount>
              </LocalAccounts>
            </UserAccounts>
            <AutoLogon>
              <Enabled>true</Enabled>
              <LogonCount>1</LogonCount>
              <Username>''${win_user_xml}</Username>
              <Password><Value>''${win_pass_xml}</Value><PlainText>true</PlainText></Password>
            </AutoLogon>
            <FirstLogonCommands>
              <SynchronousCommand wcm:action="add">
                <Order>1</Order>
                <CommandLine>powershell -NoProfile -ExecutionPolicy Bypass -Command "Set-LocalUser -Name ''${ps_user} -PasswordNeverExpires \$true; reg import ((Get-Volume -FileSystemLabel AUTOUNATTEND).DriveLetter + ':\RDPApps.reg'); Enable-NetFirewallRule -Group '@FirewallAPI.dll,-28752'; Get-NetConnectionProfile | Set-NetConnectionProfile -NetworkCategory Private; powercfg /change standby-timeout-ac 0; powercfg /h off; \$v = Get-Volume -FileSystemLabel 'virtio-win*'; Start-Process msiexec -Wait -ArgumentList '/i', (\$v.DriveLetter + ':\virtio-win-gt-x64.msi'), '/qn', '/norestart'"</CommandLine>
              </SynchronousCommand>
            </FirstLogonCommands>
          </component>
        </settings>
      </unattend>
      EOF

      echo "Creating the disk and setup ISO in $images_dir (needs sudo)"
      mkisofs -quiet -J -R -V AUTOUNATTEND -o "$tmp_dir/unattend.iso" "$tmp_dir/unattend"
      sudo install -m 0600 "$tmp_dir/unattend.iso" "$unattend_iso"
      [ -f "$disk_path" ] || sudo qemu-img create -q -f qcow2 -o preallocation=metadata "$disk_path" "$disk_size"

      # The CDs are optional, so deleting the ISOs after install doesn't stop the VM from booting.
      # QEMU runs as root, so libvirt needn't chown the ISOs (it would make yours root-owned).
      cat > "$tmp_dir/domain.xml" <<EOF
      <domain type='kvm'>
        <name>$vm_name</name>
        <memory unit='GiB'>$max_ram_gib</memory>
        <!-- libvirt adds a virtio balloon by default; it lets virsh setmem grow or shrink Windows'
             RAM live. Windows doesn't return the RAM it frees on its own (free page reporting
             is Linux-guest only). -->
        <currentMemory unit='GiB'>$ram_gib</currentMemory>
        <vcpu>$vcpus</vcpu>
        <iothreads>1</iothreads>
        <os firmware='efi'>
          <type arch='x86_64' machine='q35'>hvm</type>
          <firmware>
            <feature enabled='yes' name='secure-boot'/>
            <!-- QEMU's edk2 has no image with Microsoft keys; a Secure Boot capable firmware in setup mode is enough for Win11. -->
            <feature enabled='no' name='enrolled-keys'/>
          </firmware>
        </os>
        <features>
          <acpi/>
          <apic/>
          <hyperv mode='custom'>
            <relaxed state='on'/>
            <vapic state='on'/>
            <spinlocks state='on' retries='8191'/>
            <vpindex state='on'/>
            <runtime state='on'/>
            <synic state='on'/>
            <stimer state='on'><direct state='on'/></stimer>
            <reset state='on'/>
            <frequencies state='on'/>
            <reenlightenment state='on'/>
            <tlbflush state='on'/>
            <ipi state='on'/>
          </hyperv>
          <vmport state='off'/>
          <smm state='on'/>
        </features>
        <cpu mode='host-passthrough' migratable='off'>
          <topology sockets='1' cores='$vcpus' threads='1'/>
          <cache mode='passthrough'/>
          <!-- Without VMX, Windows can't turn on VBS/Memory Integrity, which would run it nested under Hyper-V. -->
          <feature policy='disable' name='vmx'/>
        </cpu>
        <clock offset='localtime'>
          <timer name='rtc' tickpolicy='catchup'/>
          <timer name='pit' tickpolicy='delay'/>
          <timer name='hpet' present='no'/>
          <timer name='hypervclock' present='yes'/>
        </clock>
        <devices>
          <controller type='scsi' model='virtio-scsi'>
            <driver queues='$vcpus' iothread='1'/>
          </controller>
          <controller type='usb' model='qemu-xhci'/>
          <disk type='file' device='disk'>
            <driver name='qemu' type='qcow2' cache='none' io='io_uring' discard='unmap' detect_zeroes='unmap'/>
            <source file='$disk_path'/>
            <target dev='sda' bus='scsi'/>
            <boot order='1'/>
          </disk>
          <disk type='file' device='cdrom'>
            <source file='$win_iso' startupPolicy='optional'><seclabel model='dac' relabel='no'/></source>
            <target dev='sdb' bus='sata'/>
            <readonly/>
            <boot order='2'/>
          </disk>
          <disk type='file' device='cdrom'>
            <source file='${pkgs.virtio-win.src}' startupPolicy='optional'><seclabel model='dac' relabel='no'/></source>
            <target dev='sdc' bus='sata'/>
            <readonly/>
          </disk>
          <disk type='file' device='cdrom'>
            <source file='$unattend_iso' startupPolicy='optional'/>
            <target dev='sdd' bus='sata'/>
            <readonly/>
          </disk>
          <interface type='network'>
            <source network='default'/>
            <model type='virtio'/>
            <driver name='vhost' queues='$vcpus'/>
          </interface>
          <tpm model='tpm-crb'>
            <backend type='emulator' version='2.0'/>
          </tpm>
          <graphics type='spice'/>
          <video>
            <model type='virtio'/>
          </video>
          <input type='tablet' bus='usb'/>
          <redirdev bus='usb' type='spicevmc'/>
        </devices>
      </domain>
      EOF

      echo "Writing $winapps_conf"
      mkdir -p "$(dirname "$winapps_conf")"
      (
        umask 077
        cat > "$winapps_conf" <<EOF
      WAFLAVOR="libvirt"
      VM_NAME="$vm_name"
      RDP_USER=$win_user_sh
      RDP_PASS=$win_pass_sh
      RDP_FLAGS="/cert:tofu /sound /microphone +home-drive"
      AUTOPAUSE="on"
      EOF
      )

      virsh define "$tmp_dir/domain.xml"
      virsh start "$vm_name"
      # The ISO's "Press any key to boot from CD" prompt times out into "no bootable option"; answer it.
      for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
        sleep 1
        virsh send-key "$vm_name" KEY_ENTER >/dev/null
      done
      echo
      echo "Windows 11 is installing. To watch it:"
      echo "  virt-manager --show-domain-console '$vm_name'"
      echo "When it reaches the desktop:"
      echo "  sudo rm $unattend_iso   # it holds the password in plain text"
      echo "  winapps-setup --user"
    '';
  };
in
{
  # Plain `virsh` (WinApps, win11-bootstrap) would otherwise use the per-user qemu:///session.
  xdg.configFile."libvirt/libvirt.conf".text = ''
    uri_default = "qemu:///system"
  '';

  xdg.desktopEntries = {
    windows-vm-shutdown = {
      name = "Windows: Shut down";
      comment = "Shut the Windows VM down normally";
      exec = "${stopVm} shutdown";
      icon = "${shutdownIcon}";
      categories = [ "System" ];
    };
    windows-vm-hibernate = {
      name = "Windows: Hibernate";
      comment = "Save the Windows VM to disk and free its RAM";
      exec = "${stopVm} hibernate";
      icon = "${hibernateIcon}";
      categories = [ "System" ];
    };
  };

  home.packages = [
    win11Bootstrap
    winapps
  ];

  # winapps-setup writes WinApps' full store path into every launcher, so they all break
  # once an update and a garbage collection remove that build. Point them at the current one.
  home.activation.winappsLaunchers = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    { grep -lIZsd skip '/nix/store/[^/]*-winapps-[^/]*/bin/winapps' \
        "$HOME"/.local/share/applications/*.desktop "$HOME"/.local/bin/* || true; } \
      | run xargs -0r sed -i 's|/nix/store/[^/]*-winapps-[^/]*/bin/winapps|${winapps}/bin/winapps|' \
      || warnEcho "winapps: failed to update the launchers, skipping"
  '';
}
