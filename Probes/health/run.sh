# What each source of macOS says about the battery and the disks, without administrator.
mkdir -p out/raw-health; O=out/raw-health
sw_vers; sysctl -n hw.model machdep.cpu.brand_string
time system_profiler -json SPPowerDataType > $O/power.json; cat $O/power.json | head -60
for t in SPNVMeDataType SPSerialATADataType SPStorageDataType SPUSBDataType SPThunderboltDataType SPUSBHostDataType; do system_profiler -json $t > $O/$t.json 2>&1; done
echo "== NVMe"; cat $O/SPNVMeDataType.json | head -60
echo "== SATA"; cat $O/SPSerialATADataType.json | head -60
ioreg -a -r -c AppleSmartBattery > $O/battery.plist; ls -l $O/battery.plist
pmset -g batt; pmset -g ps
time diskutil list -plist > $O/list.plist; diskutil list
time diskutil list -plist physical > $O/physical.plist; diskutil list physical
for d in $(diskutil list -plist | plutil -extract WholeDisks json -o - - | tr -d '[]"' | tr ',' ' '); do
  diskutil info -plist $d > $O/info-$d.plist; echo "== $d"; plutil -p $O/info-$d.plist | head -120
done
echo "== a disk image, mounted"
hdiutil create -size 20m -fs HFS+ -volname Sample "$TMPDIR/sample.dmg" > /dev/null; hdiutil attach "$TMPDIR/sample.dmg"
diskutil list; diskutil list -plist > $O/list-image.plist; diskutil list -plist physical > $O/physical-image.plist
new=$(diskutil list -plist | plutil -extract WholeDisks json -o - - | tr -d '[]"' | tr ',' '\n' | tail -1)
diskutil info -plist $new > $O/info-image.plist; plutil -p $O/info-image.plist | head -80
hdiutil detach /Volumes/Sample
for c in IOBlockStorageDevice IONVMeController IONVMeBlockStorageDevice AppleANS3NVMeController IOAHCIBlockStorageDevice IOMedia; do ioreg -a -r -c $c -d 2 > $O/ioreg-$c.plist; echo "$c $(wc -c < $O/ioreg-$c.plist)"; done
ioreg -r -c IOBlockStorageDevice -d 1 -l | head -120
ioreg -l -w0 | grep -iE '"(NVMe )?SMART|Device Characteristics|Protocol Characteristics' | cut -c1-900 | head -20
ls /System/Library/Extensions | grep -iE 'smart|nvme|ahci|virtio' 
find /System/Library/Extensions -name '*SMART*' -maxdepth 5 2>/dev/null
cat > $TMPDIR/ps.swift <<'S'
import Foundation
import IOKit.ps
let blob = IOPSCopyPowerSourcesInfo().takeRetainedValue()
let list = IOPSCopyPowerSourcesList(blob).takeRetainedValue() as [CFTypeRef]
print("sources", list.count, "providing", IOPSGetProvidingPowerSourceType(blob).takeUnretainedValue(), "time", IOPSGetTimeRemainingEstimate())
for s in list { print(IOPSGetPowerSourceDescription(blob, s).takeUnretainedValue()) }
print("adapter", IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as Any)
S
swift $TMPDIR/ps.swift
