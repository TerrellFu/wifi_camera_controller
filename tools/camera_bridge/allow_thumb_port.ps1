# Allow Camera-X1 to push JPEG thumbs to this PC on TCP 8787.
# Requires one-time Administrator elevation (UAC prompt).
# WLAN on "Public" blocks inbound by default — without this rule, msg_id 1025 hangs.

$ErrorActionPreference = 'Stop'
$name = 'Camera-X1 Thumbnail TCP 8787'

$existing = Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue
if ($existing) {
  Write-Host "Firewall rule already present: $name"
  exit 0
}

New-NetFirewallRule `
  -DisplayName $name `
  -Direction Inbound `
  -Action Allow `
  -Protocol TCP `
  -LocalPort 8787 `
  -Profile Any `
  -Description 'Camera-X1 pushes Playback thumbnails (msg_id 1025) to the Camera Bridge.'

Write-Host "Added firewall rule: $name (TCP 8787 inbound allow)"
