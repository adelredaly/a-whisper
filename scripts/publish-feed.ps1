# Publish the newest Windows installer to the public update feed.
#
# The installer is downloaded straight from this repo's own Actions artifact, so
# no file ever passes through a person or a browser. UPDATES_TOKEN is a
# fine-grained token scoped to adelredaly/a-whisper-updates with Contents: read and
# write. It is only ever read from the environment.
$ErrorActionPreference = 'Stop'

$repo = $env:GITHUB_REPOSITORY            # adelredaly/a-whisper (private, source)
$feed = 'adelredaly/a-whisper-updates'      # public, release assets only
$token = $env:UPDATES_TOKEN
if (-not $token) { throw 'UPDATES_TOKEN is not set' }

$gh = @{ Authorization = "Bearer $env:GITHUB_TOKEN"; 'X-GitHub-Api-Version' = '2022-11-28'; Accept = 'application/vnd.github+json' }
$feedHeaders = @{ Authorization = "Bearer $token"; 'X-GitHub-Api-Version' = '2022-11-28'; Accept = 'application/vnd.github+json' }

function Api($method, $url, $headers, $body) {
  $p = @{ Method = $method; Uri = $url; Headers = $headers }
  if ($body) { $p.Body = ($body | ConvertTo-Json -Depth 8); $p.ContentType = 'application/json' }
  return Invoke-RestMethod @p
}

Write-Host '=== newest installer artifact'
$arts = Api GET "https://api.github.com/repos/$repo/actions/artifacts?name=a-whisper-windows-x64&per_page=20" $gh
$art = $arts.artifacts | Where-Object { -not $_.expired } | Sort-Object created_at -Descending | Select-Object -First 1
if (-not $art) { throw 'no a-whisper-installer artifact found' }
Write-Host "  $($art.name) from run $($art.workflow_run.id), $([math]::Round($art.size_in_bytes/1MB,1)) MB, created $($art.created_at)"

$zip = Join-Path $env:RUNNER_TEMP 'installer.zip'
Invoke-WebRequest -Uri $art.archive_download_url -Headers $gh -OutFile $zip
$dir = Join-Path $env:RUNNER_TEMP 'installer'
Expand-Archive -Path $zip -DestinationPath $dir -Force
$setup = Get-ChildItem $dir -Recurse -Filter '*setup*.exe' | Select-Object -First 1
if (-not $setup) { throw 'no setup exe inside the artifact' }
$sigFile = Get-ChildItem $dir -Recurse -Filter '*.sig' | Select-Object -First 1
if (-not $sigFile) { throw 'no .sig inside the artifact' }

# version comes from the installer's own file name, so the feed always matches
# the build it points at
$version = ($setup.BaseName -replace '^.*?_', '') -replace '_x64.*$', ''
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "cannot read a version from '$($setup.Name)'" }
if ($setup.Name -notlike "*$version*") {
  throw "refusing to publish: the installer is '$($setup.Name)' but the manifest says version $version"
}
$assetName = "A-Whisper_${version}_x64-setup.exe"
Write-Host "  version $version -> $assetName"

$sig = (Get-Content $sigFile.FullName -Raw).Trim()
$url = "https://github.com/$feed/releases/download/v$version/$assetName"
$manifest = [ordered]@{
  version   = $version
  notes     = "A Whisper $version. TinyASR hears Arabic and English in one model: the language is picked for every sentence, so a sentence is never half Arabic and half English."
  pub_date  = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  platforms = [ordered]@{ 'windows-x86_64' = [ordered]@{ signature = $sig; url = $url } }
}
$manifestPath = Join-Path $env:RUNNER_TEMP 'latest.json'
$manifest | ConvertTo-Json -Depth 6 | Set-Content $manifestPath -Encoding utf8

Write-Host "=== release v$version on $feed"
$existing = $null
try { $existing = Api GET "https://api.github.com/repos/$feed/releases/tags/v$version" $feedHeaders } catch { $existing = $null }
if ($existing) {
  Write-Host "  release v$version already exists (id $($existing.id)), reusing it"
  $release = $existing
} else {
  $release = Api POST "https://api.github.com/repos/$feed/releases" $feedHeaders @{
    tag_name         = "v$version"
    target_commitish = 'main'
    name             = "A Whisper $version"
    body             = "Windows installer for A Whisper $version. The app updates itself from this release."
    draft            = $false
    prerelease       = $false
  }
  Write-Host "  created release $($release.html_url)"
}

function Upload($release, $path, $name) {
  $bytes = [System.IO.File]::ReadAllBytes($path)
  $uploadUrl = ($release.upload_url -replace '\{.*$', '') + "?name=$([uri]::EscapeDataString($name))"
  $h = @{ Authorization = "Bearer $token"; 'X-GitHub-Api-Version' = '2022-11-28'; Accept = 'application/vnd.github+json' }
  try {
    $r = Invoke-RestMethod -Method POST -Uri $uploadUrl -Headers $h -ContentType 'application/octet-stream' -Body $bytes
    Write-Host "  uploaded $name ($([math]::Round($bytes.Length/1MB,1)) MB)"
    return $r
  } catch {
    # PowerShell 7 keeps the API's JSON body out of Exception.Message: the
    # error code only appears in ErrorDetails, and that is where GitHub says
    # "already_exists" for an asset that is already on the release.
    $msg = "$($_.Exception.Message) $($_.ErrorDetails.Message)"
    if ($msg -match 'already_exists') { Write-Host "  $name already on the release"; return $null }
    throw
  }
}

Upload $release $setup.FullName $assetName
Upload $release $sigFile.FullName "$assetName.sig"
Upload $release $manifestPath 'latest.json'

Write-Host "=== done: $($release.html_url)"
Write-Host "feed endpoint: https://github.com/$feed/releases/latest/download/latest.json"
