[CmdletBinding()]
param(
   [Parameter(Mandatory = $true)]
   [string] $Version,

   [Parameter(Mandatory = $false)]
   [string] $OutputDirectory = (Join-Path (Join-Path $PSScriptRoot "..") "dist")
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$normalized_version = $Version.Trim()
if ($normalized_version.StartsWith("v", [System.StringComparison]::OrdinalIgnoreCase))
{
   $normalized_version = $normalized_version.Substring(1)
}

if ($normalized_version -notmatch '^[0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9A-Za-z.-]+)?$')
{
   throw "Version must look like 1.2.3, optionally with a prerelease or build suffix."
}

$repository_root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$include_source = Join-Path $repository_root "include"
$package_installer = Join-Path $PSScriptRoot "install_mql5.ps1"
$package_readme = Join-Path $repository_root "README.md"
$documentation_source = Join-Path $repository_root "docs"

if (-not (Test-Path -LiteralPath $include_source -PathType Container))
{
   throw "The repository include directory was not found: $include_source"
}

if (-not (Test-Path -LiteralPath (Join-Path $include_source "Microstructure.mqh") -PathType Leaf))
{
   throw "The public entry point include/Microstructure.mqh was not found."
}

$source_files = @(Get-ChildItem -LiteralPath $include_source -Recurse -File)
$source_relative_paths = @(Get-ChildItem -LiteralPath $include_source -Recurse -File -Name)
$unexpected_files = @($source_files | Where-Object { $_.Extension -ine ".mqh" })
if ($unexpected_files.Count -gt 0)
{
   $names = ($unexpected_files | ForEach-Object { $_.FullName }) -join ", "
   throw "The include tree contains files that are not MQL5 headers: $names"
}

if ($source_files.Count -eq 0)
{
   throw "The include tree is empty."
}

$output_path = [System.IO.Path]::GetFullPath($OutputDirectory)
New-Item -ItemType Directory -Path $output_path -Force | Out-Null

$staging_root = Join-Path ([System.IO.Path]::GetTempPath()) ("mqt-microstructure-" + [guid]::NewGuid().ToString("N"))
$package_root = Join-Path $staging_root ("mqt-microstructure-v" + $normalized_version)
$package_mql5 = Join-Path $package_root "MQL5"
$package_include = Join-Path $package_mql5 "Include"
$archive_path = Join-Path $output_path ("mqt-microstructure-v" + $normalized_version + ".zip")
$checksum_path = $archive_path + ".sha256"

try
{
   New-Item -ItemType Directory -Path $package_include -Force | Out-Null

   foreach ($relative_path in $source_relative_paths)
   {
      $source_file = Join-Path $include_source $relative_path
      $destination = Join-Path $package_include $relative_path
      $destination_directory = Split-Path -Parent $destination
      New-Item -ItemType Directory -Path $destination_directory -Force | Out-Null
      Copy-Item -LiteralPath $source_file -Destination $destination -Force
   }

   # The installer and documentation stay outside MQL5 so extracting only the
   # MQL5 directory remains a clean manual installation option.
   Copy-Item -LiteralPath $package_installer -Destination (Join-Path $package_root "install_mql5.ps1") -Force
   Copy-Item -LiteralPath $package_readme -Destination (Join-Path $package_root "README.md") -Force
   Copy-Item -LiteralPath $documentation_source -Destination $package_root -Recurse -Force

   if (Test-Path -LiteralPath $archive_path)
   {
      Remove-Item -LiteralPath $archive_path -Force
   }

   Add-Type -AssemblyName System.IO.Compression
   Add-Type -AssemblyName System.IO.Compression.FileSystem
   $archive = [System.IO.Compression.ZipFile]::Open(
      $archive_path,
      [System.IO.Compression.ZipArchiveMode]::Create
   )
   try
   {
      $package_relative_paths = @(Get-ChildItem -LiteralPath $package_root -Recurse -File -Name)
      foreach ($relative_path in $package_relative_paths)
      {
         $source_path = Join-Path $package_root $relative_path
         $entry_name = $relative_path -replace '\\', '/'
         $entry = $archive.CreateEntry(
            $entry_name,
            [System.IO.Compression.CompressionLevel]::Optimal
         )
         $input_stream = [System.IO.File]::OpenRead($source_path)
         $output_stream = $entry.Open()
         try
         {
            $input_stream.CopyTo($output_stream)
         }
         finally
         {
            $output_stream.Dispose()
            $input_stream.Dispose()
         }
      }
   }
   finally
   {
      $archive.Dispose()
   }

   $checksum = (Get-FileHash -LiteralPath $archive_path -Algorithm SHA256).Hash.ToLowerInvariant()
   Set-Content -LiteralPath $checksum_path -Value ("{0}  {1}" -f $checksum, (Split-Path -Leaf $archive_path)) -Encoding ASCII

   Write-Host ("Packaged {0} MQL5 headers." -f $source_files.Count)
   Write-Host ("Archive:  {0}" -f $archive_path)
   Write-Host ("SHA-256:  {0}" -f $checksum_path)
}
finally
{
   if (Test-Path -LiteralPath $staging_root)
   {
      Remove-Item -LiteralPath $staging_root -Recurse -Force
   }
}
