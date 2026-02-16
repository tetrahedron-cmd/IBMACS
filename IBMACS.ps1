
#Requires -Version 5.1
# Define log file
$LogFile = "C:\Windows\Logs\IBMACS.log"

function Write-Log {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )
    $timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    $entry = "$timestamp [$Level] $Message"
    Write-Host $entry
    try {
        $logDir = Split-Path $LogFile
        if (-not (Test-Path $logDir)) { New-Item -Path $logDir -ItemType Directory | Out-Null }
        Add-Content -Path $LogFile -Value $entry
    }
    catch {
        Write-Host "$timestamp [ERROR] Failed to write log: $($_.Exception.Message)"
    }
}

function Install-IBMACS {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string]$ZipFile = (Join-Path -Path (Split-Path -Parent $PSCommandPath) -ChildPath "IBM.zip"),
        [string]$ExtractRoot = "C:\Users\Public\IBM",
        [string]$ACSFolderName = "ClientSolutions",
        [string]$ACSProcessName = "acslaunch_win-64",

        # Properties locations
        [string]$PropertiesRelative = "AcsConfig.properties",
        [string]$BackupRoot = "C:\ProgramData\IBMACS\Backup",   # outside IBM folder to avoid deletion/overwrite

        # Behavior flags
        [switch]$BackupProperties,   # backup if existing
        [switch]$ReplaceProperties   # if set, keep the one from zip; if not set, restore the backup over it
    )

   Write-Log "Starting IBM ACS installation..."

    $ACSPath = Join-Path $ExtractRoot $ACSFolderName
    $ExistingProperties = Join-Path $ACSPath $PropertiesRelative

    # --- Step 0: Pre-flight checks ---
    if (-not (Test-Path $ZipFile)) {
        Write-Log "Zip file not found: $ZipFile" -Level ERROR
        throw "Zip file missing."
    }

    # --- Step 1: Stop ACS if running ---
	
#$exePath = "C:\users\public\IBM\ClientSolutions\Start_Programs\Windows_x86-64\acslaunch_win-64.exe"
#$arguments = "-splash:nosplash -norecurse /PLUGIN=maint /killdaemon"

#Start-Process -FilePath $exePath -ArgumentList $arguments -Wait -ErrorAction SilentlyContinue

    Write-Log "Checking for running processes: acslaunch_win-64 or rundll32"
    $proc = Get-Process -Name $ACSProcessName -ErrorAction SilentlyContinue
    $rundll = Get-Process -Name 'rundll32' -ErrorAction SilentlyContinue
    if ($proc) {
        Write-Log "Process $ACSProcessName is running. Terminating..."
        Stop-Process -Name $ACSProcessName -Force -ErrorAction SilentlyContinue
        Write-Log "Process terminated successfully."
    }
    else {
        Write-Log "Process $ACSProcessName is not running."
    }

    if ($rundll) {
        Write-Log "Process rundll32 is running. Terminating..."
        Stop-Process -Name 'rundll32' -Force -ErrorAction SilentlyContinue
        Write-Log "Process terminated successfully."
    }
    else {
        Write-Log "Process rundll32 is not running."
    }

    # --- Step 2: BACKUP existing properties BEFORE extraction ---
    $BackupMade = $false
    $BackupFile = $null
    try {
        if ($BackupProperties) {
            if (Test-Path $ExistingProperties) {
                if (-not (Test-Path $BackupRoot)) {
                    Write-Log "Creating backup root: $BackupRoot"
                    New-Item -Path $BackupRoot -ItemType Directory -Force | Out-Null
                }
                $BackupFile = Join-Path $BackupRoot ("AcsConfig.properties.bak_" + (Get-Date -Format 'yyyyMMdd_HHmmss'))
                Copy-Item -Path $ExistingProperties -Destination $BackupFile -Force
                Write-Log "Backed up existing properties to: $BackupFile"
                $BackupMade = $true
            }
            else {
                Write-Log "No existing properties found to back up at: $ExistingProperties"
            }
        }
        else {
            Write-Log "BackupProperties flag not set; skipping backup."
        }
    }
    catch {
        Write-Log "Failed to back up properties: $($_.Exception.Message)" -Level WARN
    }

    # --- Step 3: Prepare extract root and clear ONLY ACS folder ---
    if (-not (Test-Path $ExtractRoot)) {
        Write-Log "Creating extract root: $ExtractRoot"
        New-Item -Path $ExtractRoot -ItemType Directory -Force | Out-Null
    }
    else {
        Write-Log "Extract root exists: $ExtractRoot"
    }

    if (Test-Path $ACSPath) {
        Write-Log "Removing previous ACS folder: $ACSPath"
		$proc = Get-Process -Name $ACSProcessName -ErrorAction SilentlyContinue
        Stop-Process -Name $ACSProcessName -Force -ErrorAction SilentlyContinue
		
        Remove-Item -Path $ACSPath -Recurse -Force -ErrorAction SilentlyContinue
    }

    # --- Step 4: EXTRACT zip (this may lay down a new AcsConfig.properties) ---
    Write-Log "Extracting '$ZipFile' to '$ExtractRoot'..."
    Expand-Archive -Path $ZipFile -DestinationPath $ExtractRoot -Force
    Write-Log "Extraction completed."

    # --- Step 5: VERIFY ACS folder ---
    if (-not (Test-Path $ACSPath)) {
        Write-Log "Expected ACS folder not found after extraction: $ACSPath" -Level ERROR
        throw "ACS folder missing in extracted content."
    }

    # --- Step 6: RESTORE / PRESERVE properties AFTER extraction ---
    try {
        $PostExtractProperties = Join-Path $ACSPath $PropertiesRelative
        if ($ReplaceProperties) {
            Write-Log "ReplaceProperties flag set; keeping properties from zip. No restore."
        }
        else {
            if ($BackupMade -and (Test-Path $BackupFile)) {
                Write-Log "Restoring backed-up properties over post-extraction file: $PostExtractProperties"
                Copy-Item -Path $BackupFile -Destination $PostExtractProperties -Force
                Write-Log "Properties restored."
            }
            else {
                Write-Log "No backup available to restore; leaving post-extraction properties as-is."
            }
        }
    }
    catch {
        Write-Log "Failed to restore properties: $($_.Exception.Message)" -Level WARN
    }

    # --- Step 7: Permissions (optional) ---
    try {
        Write-Log "Ensuring Everyone has read & execute on '$ACSPath'..."
        $acl = Get-Acl $ACSPath
        $rule = New-Object System.Security.AccessControl.FileSystemAccessRule("Everyone", "ReadAndExecute", "ContainerInherit, ObjectInherit", "None", "Allow")
        $acl.AddAccessRule($rule)
        Set-Acl -Path $ACSPath -AclObject $acl
        Write-Log "Permissions updated."
    }
    catch {
        Write-Log "Failed to update permissions: $($_.Exception.Message)" -Level WARN
    }

    Write-Log "IBM ACS installation completed."
}

function New-Install {    

[CmdletBinding()]
param(
    [string]$ZipFile = (Join-Path -Path (Split-Path -Parent $PSCommandPath) -ChildPath "IBM.zip"),
    #[string]$ZipFile = (Join-Path -Path "C:\S" -ChildPath "IBM.zip"),
    
    [string]$ExtractRoot = "C:\Users\Public\IBM",

    [string]$ACSFolderName = "ClientSolutions\Start_Programs\Windows_x86-64",
    [string]$ACSProgram = "acslaunch_win-64.exe"
)

Write-Log "Starting NEW INSTALL process..."
    Write-Log "Checking for running processes: acslaunch_win-64 or rundll32"
    $proc = Get-Process -Name $ACSProcessName -ErrorAction SilentlyContinue
    $rundll = Get-Process -Name 'rundll32' -ErrorAction SilentlyContinue
    if ($proc) {
        Write-Log "Process $ACSProcessName is running. Terminating..."
        Stop-Process -Name $ACSProcessName -Force -ErrorAction SilentlyContinue
        Write-Log "Process terminated successfully."
    }
    else {
        Write-Log "Process $ACSProcessName is not running."
    }

    if ($rundll) {
        Write-Log "Process rundll32 is running. Terminating..."
        Stop-Process -Name 'rundll32' -Force -ErrorAction SilentlyContinue
        Write-Log "Process terminated successfully."
    }
    else {
        Write-Log "Process rundll32 is not running."
    }
# Ensure zip exists
if (-not (Test-Path $ZipFile)) {
    Write-Log "Zip file not found: $ZipFile" -Level ERROR
    throw "Zip file missing."
}

# Extract IBM.zip to temp folder
Write-Log "Extracting '$ZipFile' to '$ExtractRoot'..."
Expand-Archive -Path $ZipFile -DestinationPath $ExtractRoot -Force
Write-Log "Extraction completed."

# --- NEW: Copy shortcuts to Public Desktop ---
$publicDesktop = "C:\Users\Public\Desktop"

$sourceShortcuts = @(
    "C:\Users\Public\IBM\ClientSolutions\Access Client Solutions.lnk",
    "C:\Users\Public\IBM\ClientSolutions\ACS Session Mgr.lnk"
)

foreach ($src in $sourceShortcuts) {
    if (Test-Path $src) {
        Copy-Item -Path $src -Destination $publicDesktop -Force
        Write-Log "Copied shortcut: $src to $publicDesktop"
    }
    else {
      
      Write-Log "Shortcut not found: $src" -Level WARN
    }
}

Write-Log "New-Install process finished successfully."
# Setting file type associations
Write-log "Setting filetype associations .hod"
Start-Process cmd -ArgumentList '/c assoc .hod=AcsFile' -ErrorAction SilentlyContinue
Write-log "Setting filetype associations Acsfile"
Start-Process cmd -ArgumentList '/c ftype Acsfile="C:\WINDOWS\system32\conhost.exe" "C:\Users\Public\IBM\ClientSolutions\Start_Programs\Windows_x86-64\acslaunch_win-64.exe" "%1"' -ErrorAction SilentlyContinue
Write-Log "Process completed with exit code: $($process.ExitCode)"
}


 if (-not (Test-Path "C:\Users\Public\IBM\ClientSolutions\Start_Programs\Windows_x86-64\acslaunch_win-64.exe")) {
    New-Install
 } else {
   Install-IBMACS -BackupProperties
 }


# Examples:
#Install-IBMACS -BackupProperties            # backs up existing and restores after extraction
# Install-IBMACS -BackupProperties -ReplaceProperties  # backs up existing, but keeps the new one from the zip
#Install-IBMACS                               # no backup; zipÃ¢â‚¬â„¢s properties remain if present
 #Uninstall-IBMACS						#removes IBM folder and shortcuts
