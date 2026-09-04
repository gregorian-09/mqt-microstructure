[CmdletBinding(SupportsShouldProcess = $true)]
param(
   [Parameter(Mandatory = $false)]
   [string] $PackagePath,

   [Parameter(Mandatory = $false)]
   [string] $TerminalDataPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Resolve-MqtTerminalDataPath
{
   param([string] $RequestedPath)

   if (-not [string]::IsNullOrWhiteSpace($RequestedPath))
   {
      $resolved = Resolve-Path -LiteralPath $RequestedPath -ErrorAction Stop
      $include_path = Join-Path $resolved.Path "MQL5\Include"
      if (-not (Test-Path -LiteralPath $include_path -PathType Container))
      {
         throw "The selected path is not a MetaTrader 5 data folder: $($resolved.Path)"
      }
      return $resolved.Path
   }

   $application_data = [Environment]::GetFolderPath("ApplicationData")
   $terminal_root = Join-Path $application_data "MetaQuotes\Terminal"
   $candidates = @()

   if (Test-Path -LiteralPath $terminal_root -PathType Container)
   {
      $candidates = @(
         Get-ChildItem -LiteralPath $terminal_root -Directory |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "MQL5\Include") } |
            ForEach-Object { $_.FullName }
      )
   }

   if ($candidates.Count -eq 1)
   {
      return $candidates[0]
   }

   if ($candidates.Count -gt 1)
   {
      $paths = $candidates -join [Environment]::NewLine
      throw "Multiple MetaTrader data folders were found. Re-run with -TerminalDataPath and choose one:`n$paths"
   }

   throw "No MetaTrader 5 data folder was found automatically. Open MetaTrader, choose File > Open Data Folder, and re-run with that path via -TerminalDataPath."
}

$package_root = $PSScriptRoot
$temporary_root = $null

try
{
   if (-not [string]::IsNullOrWhiteSpace($PackagePath))
   {
      $package_file = Resolve-Path -LiteralPath $PackagePath -ErrorAction Stop
      if ([System.IO.Path]::GetExtension($package_file.Path) -ine ".zip")
      {
         throw "PackagePath must point to a .zip archive."
      }

      $temporary_root = Join-Path ([System.IO.Path]::GetTempPath()) ("mqt-install-" + [guid]::NewGuid().ToString("N"))
      New-Item -ItemType Directory -Path $temporary_root -Force | Out-Null
      Expand-Archive -LiteralPath $package_file.Path -DestinationPath $temporary_root -Force
      $package_root = $temporary_root
   }

   $source_include = Join-Path $package_root "MQL5\Include"
   $public_header = Join-Path $source_include "Microstructure.mqh"
   if (-not (Test-Path -LiteralPath $public_header -PathType Leaf))
   {
      throw "The package does not contain MQL5\Include\Microstructure.mqh."
   }

   $package_relative_paths = @(Get-ChildItem -LiteralPath $source_include -Recurse -File -Name)
   $package_files = @($package_relative_paths | ForEach-Object { Get-Item -LiteralPath (Join-Path $source_include $_) })
   $unexpected_files = @($package_files | Where-Object { $_.Extension -ine ".mqh" })
   if ($unexpected_files.Count -gt 0)
   {
      throw "The package Include tree contains files other than .mqh headers."
   }

   $target_data_path = Resolve-MqtTerminalDataPath $TerminalDataPath
   $target_include = Join-Path $target_data_path "MQL5\Include"
   $copied_count = 0

   foreach ($relative_path in $package_relative_paths)
   {
      $destination = Join-Path $target_include $relative_path

      if ($PSCmdlet.ShouldProcess($destination, "Install MQT header $relative_path"))
      {
         $destination_directory = Split-Path -Parent $destination
         New-Item -ItemType Directory -Path $destination_directory -Force | Out-Null
         Copy-Item -LiteralPath (Join-Path $source_include $relative_path) -Destination $destination -Force
         $copied_count++
      }
   }

   Write-Host ("Installed {0} MQT headers into {1}" -f $copied_count, $target_include)
}
finally
{
   if ($null -ne $temporary_root -and (Test-Path -LiteralPath $temporary_root))
   {
      Remove-Item -LiteralPath $temporary_root -Recurse -Force
   }
}
