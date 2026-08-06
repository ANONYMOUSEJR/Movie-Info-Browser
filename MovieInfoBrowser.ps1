# MovieInfoBrowser.ps1  —  v1.2
#
# ============================================================
# WHAT THIS DOES
# - Scans movie folders using the same logic as MovieListGenerator.ps1
# - Presents a paginated, numbered, interactive movie browser
# - Fetches detailed movie info from TMDB (The Movie Database) REST API
# - Caches results locally in MovieInfoCache.json
# - Supports: multi-select, filters, sorting, batch export, random
#   picker, statistics, watch tracking, queue, similar movies,
#   watched list view, watched/queue list export & import (.json)
#
# SETUP
# 1. Get a free API key from https://www.themoviedb.org/settings/api
# 2. Paste it into $TmdbApiKey below
# 3. Place this script in your movie library root folder
# 4. Run it!
#
# Type ? or h in the movie list for full command reference.
# Set $env:NOANSI = '1' before running to suppress color output.
# Drag & drop a MIB_*.json list export onto the window at almost
# any prompt to open the import screen.
# ============================================================

Set-StrictMode -Version 1.0
$ErrorActionPreference = 'Stop'

# --- Always operate from the script's own directory ---
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Definition
Set-Location $ScriptDir
$RootPrefix = $ScriptDir.TrimEnd('\')

# ============================================================
# USER CONFIGURATION
# ============================================================

# --- TMDB API Key (Supports either v3 API Key OR v4 API Read Access Token) ---
$TmdbApiKey = 'YOUR_API_KEY_HERE'

# --- Page size ---
# Number of movies to display per page in the interactive list.
# Range: >= 1. Recommended default: 45
$PageSize = 45

# --- Render delay (Aesthetics) ---
# Delay in milliseconds when rendering list rows for visual fade-in effect.
# Range: >= 0 (0 disables delay). Recommended default: 1
$RenderDelayMs = 1

# --- Cache file path ---
# The path where metadata, watch queue, and watched logs are cached.
# Default: Join-Path $RootPrefix 'MovieInfoCache.json'
$CacheFile = Join-Path $RootPrefix 'MovieInfoCache.json'

# --- Batch export settings ---
# Delay in milliseconds between TMDB API requests during batch exports to respect rate limits.
# Range: >= 0. Recommended default: 25
$BatchDelayMs = 25

# Delay in milliseconds to wait before retrying a failed TMDB API request.
# Range: >= 1000. Recommended default: 3000
$RetryDelayMs = 3000

# Maximum number of retries for a failed API call before skipping.
# Range: >= 1. Recommended default: 3
$MaxRetries   = 3

# --- Concurrency Thread Count ---
# Number of background threads/runspaces to use for directory scanning.
# Set to 1 to bypass RunspacePool overhead and run sequentially.
# Recommended default: 4. Set to 1 on single-core systems.
$ThreadCount = 4

# --- Video Extensions ---
# List of file extensions (including leading dot) to scan for inside movie directories.
# Valid values: array of strings. Recommended default: @('.mkv', '.mp4', '.avi', '.m4v', '.wmv', '.mov', '.flv', '.webm')
$VideoExtensions = @('.mkv', '.mp4', '.avi', '.m4v', '.wmv', '.mov', '.flv', '.webm')

# --- Exclude Folders ---
# List of folder names that should be ignored during directory scanning.
# Valid values: array of strings. Recommended default: @('Subs', 'Sample', 'Language Options', 'Extras', 'Bonus', 'Behind the Scenes')
$ExcludeFolders = @('Subs', 'Sample', 'Language Options', 'Extras', 'Bonus', 'Behind the Scenes')

# --- Ignore list ---
# Top-level folder names to completely skip during scanning. Ignored folders
# are never listed and never scanned into.
# Matching is case-insensitive and PARTIAL: a folder is ignored if its name
# CONTAINS any of these strings (e.g. 'Season' also skips 'Season 1').
# Also applies to any path inside recursed containers.
# Valid values: array of strings.
$IgnoreList = @(
    'Season'
    'Specials'
    'Extras'
)

# --- Recurse list ---
# Folder names treated as CONTAINERS instead of movies. The script scans
# inside these folders, and every subfolder containing a video file becomes
# its own movie entry (displayed as Container\Subfolder).
# Use for franchise/collection folders (e.g. 'Kung Fu Panda' containing
# 'Kung Fu Panda 1', 'Kung Fu Panda 2', ...).
# Names must match the folder name exactly (case-insensitive).
# A warning is shown at startup if a listed folder doesn't exist.
# Valid values: array of strings.
$RecurseList = @(
)

# --- Recurse-skip list ---
# Folder names to skip ONLY inside recursed containers - e.g. subtitle or
# sample folders sitting next to the actual movies. Skipped folders are
# never listed as movie entries.
# Matching is case-insensitive and partial. Has no effect on top-level
# folders outside the Recurse list (use $IgnoreList/$ExcludeFolders for those).
# Valid values: array of strings.
$RecurseSkipList = @(
    'Subs'
    'Sample'
    'Language Options'
)

# ============================================================
# ANSI COLORS
# ============================================================
$NoAnsi = ($env:NOANSI -eq '1')

if ($NoAnsi) {
    $C = @{ Red=''; Grn=''; Org=''; Pnk=''; Prp=''; Cyn=''; Wht=''; Bld=''; Dim=''; Ylw=''; Rst='' }
} else {
    $e = [char]0x1B
    $C = @{
        Red = "$e[31m"
        Grn = "$e[32m"
        Org = "$e[93m"
        Pnk = "$e[95m"
        Prp = "$e[35m"
        Cyn = "$e[96m"
        Wht = "$e[97m"
        Bld = "$e[1m"
        Dim = "$e[2m"
        Ylw = "$e[33m"
        Rst = "$e[0m"
    }
}

# ============================================================
# VALIDATE API KEY
# ============================================================
if ($TmdbApiKey -eq 'YOUR_API_KEY_HERE' -or [string]::IsNullOrWhiteSpace($TmdbApiKey)) {
    $Host.UI.WriteErrorLine('')
    $Host.UI.WriteErrorLine('============================================================')
    $Host.UI.WriteErrorLine('  ERROR: TMDB API key is not configured!')
    $Host.UI.WriteErrorLine('')
    $Host.UI.WriteErrorLine('  1. Sign up at https://www.themoviedb.org/')
    $Host.UI.WriteErrorLine('  2. Go to Settings -> API -> Request an API Key')
    $Host.UI.WriteErrorLine('  3. Open this script and paste your key into $TmdbApiKey')
    $Host.UI.WriteErrorLine('============================================================')
    $Host.UI.WriteErrorLine('')
    [void](Read-Host 'Press Enter to close . . .')
    exit 1
}

# ============================================================
# BUILD O(1) LOOKUP SETS
# ============================================================
$IgnoreSet = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]$IgnoreList,
    [System.StringComparer]::OrdinalIgnoreCase
)
$RecurseSet = [System.Collections.Generic.HashSet[string]]::new(
    [string[]]$RecurseList,
    [System.StringComparer]::OrdinalIgnoreCase
)

# ============================================================
# HELPER: Request builder that supports v3 and v4 API tokens
# ============================================================
function Get-TmdbRequestParams {
    param(
        [string]$Path,
        [hashtable]$QueryParams = @{}
    )

    $headers = @{}
    $uriParams = @{}
    foreach ($key in $QueryParams.Keys) {
        if ($QueryParams[$key] -ne $null -and $QueryParams[$key] -ne '') {
            $uriParams[$key] = $QueryParams[$key]
        }
    }

    # Auto-detect if API key is a v4 Read Access Token (starts with ey...)
    if ($TmdbApiKey.StartsWith('ey', [System.StringComparison]::OrdinalIgnoreCase)) {
        $headers['Authorization'] = "Bearer $TmdbApiKey"
    } else {
        $uriParams['api_key'] = $TmdbApiKey
    }

    # Build query string
    $qParts = @()
    foreach ($key in $uriParams.Keys) {
        $qParts += "$key=$([System.Uri]::EscapeDataString($uriParams[$key]))"
    }
    $queryString = $qParts -join '&'

    $fullUri = "https://api.themoviedb.org/3/$($Path.TrimStart('/'))"
    if ($queryString) {
        $fullUri += "?$queryString"
    }

    return @{
        Uri     = $fullUri
        Headers = $headers
    }
}

# ============================================================
# HELPER: partial match against a list (case-insensitive)
# ============================================================
function Test-PartialMatch {
    param([string]$Subject, [string[]]$Patterns)
    foreach ($pattern in $Patterns) {
        if ($Subject.IndexOf($pattern, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
            return $true
        }
    }
    return $false
}

# ============================================================
# HELPER: colorized path for recursed entries
# ============================================================
function Format-ColorizedPath {
    param([string]$RelPath)
    if ([string]::IsNullOrWhiteSpace($RelPath)) { return '' }
    $parts = $RelPath.Split('\')
    $sb = [System.Text.StringBuilder]::new()
    for ($i = 0; $i -lt $parts.Count; $i++) {
        if ($i -lt $parts.Count - 1) {
            [void]$sb.Append("$($C.Org)$($parts[$i])$($C.Rst)$($C.Pnk)\$($C.Rst)")
        } else {
            [void]$sb.Append("$($C.Grn)$($parts[$i])$($C.Rst)")
        }
    }
    return $sb.ToString()
}

# ============================================================
# HELPER: detect a drag-and-dropped / pasted .json file path
# ============================================================
function Get-DroppedJsonPath {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $t = $Text.Trim()
    # Strip a leading call operator some shells paste
    if ($t.StartsWith('&')) { $t = $t.Substring(1).Trim() }
    # Strip surrounding quotes the shell/terminal may add
    $t = $t.Trim('"').Trim("'").Trim()
    if ($t -match '\.json$' -and (Test-Path -LiteralPath $t -PathType Leaf)) {
        return $t
    }
    return $null
}

# ============================================================
# HELPER: clean movie folder name for TMDB search
# ============================================================
function Clean-MovieName {
    param([string]$FolderName)
    if ($FolderName.Contains('\')) { $FolderName = $FolderName.Split('\')[-1] }
    $name = $FolderName

    $year = $null
    if ($name -match '[\(\[\.\s_]((19|20)\d{2})[\)\]\.\s_]') { $year = $Matches[1] }
    elseif ($name -match '((19|20)\d{2})$') { $year = $Matches[1] }

    $name = $name -replace '[._]', ' '
    $name = $name -replace '[\(\[]?(19|20)\d{2}[\)\]]?', ''
    $name = $name -replace '\b(2160p|1080p|720p|480p|4K|UHD)\b', ''
    $name = $name -replace '\b(x264|x265|h264|h265|HEVC|AVC|AV1|10bit|HDR|HDR10|DV|Dolby\s*Vision)\b', ''
    $name = $name -replace '\b(BluRay|Blu-Ray|BRRip|BDRip|WEBRip|WEB-DL|WEBDL|WEB|HDRip|DVDRip|DVDScr|HDTV|AMZN|NF|DSNP|HMAX|ATVP|Remux)\b', ''
    
    # Audio channels including spaces/hyphens
    $name = $name -replace '\b(DTS|DTS-HD|DTS-X|TrueHD|Atmos|AAC|AC3|EAC3|FLAC|DD\s*5[\.\s-]*1|7\s*[\.\s-]*1|5\s*[\.\s-]*1|2\s*[\.\s-]*0)\b', ''
    
    # File sizes
    $name = $name -replace '\b(\d+(\.\d+)?\s*(MB|GB|mb|gb|Gb|Mb))\b', ''

    $name = $name -replace '\[.*?\]', ''
    $name = $name -replace '\(.*?\)', ''
    $name = $name -replace '\b(EXTENDED|UNRATED|DIRECTORS\s*CUT|REMASTERED|PROPER|IMAX|LIMITED|THEATRICAL|DC|SE|CE)\b', ''
    
    # Extras and features
    $name = $name -replace '\b(Extras?|Bonus|Featurettes?|Specials?|Behind\s*the\s*Scenes|Deleted\s*Scenes)\b', ''

    $name = $name -replace '\s*-\s*\w+$', ''
    $name = ($name -replace '\s+', ' ').Trim()
    $name = $name -replace '\s*[\+\-&\s]+\s*$', '' # clean trailing symbols
    $name = $name.Trim()

    return @{ Title = $name; Year = $year }
}

# ============================================================
# HELPER: format currency
# ============================================================
function Format-Currency {
    param([long]$Amount)
    if ($Amount -le 0) { return $null }
    return '$' + $Amount.ToString('N0')
}

# ============================================================
# HELPER: format runtime
# ============================================================
function Format-Runtime {
    param([int]$Minutes)
    if ($Minutes -le 0) { return 'N/A' }
    $hours = [Math]::Floor($Minutes / 60)
    $mins  = $Minutes % 60
    if ($hours -gt 0) { return "${hours}h ${mins}m" } else { return "${mins}m" }
}

# ============================================================
# HELPER: star rating bar
# ============================================================
function Format-StarRating {
    param([double]$Rating)
    $filled = [Math]::Max(0, [Math]::Min(5, [Math]::Round($Rating / 2)))
    $empty  = 5 - $filled
    return "$($C.Org)" + ([string]::new([char]0x2605, $filled)) + "$($C.Dim)" + ([string]::new([char]0x2606, $empty)) + "$($C.Rst)"
}

# ============================================================
# HELPER: word-wrap text
# ============================================================
function Get-WrappedText {
    param([string]$Text, [int]$Width = 60)
    $lines = @()
    $words = $Text -split '\s+'
    $current = ''
    foreach ($word in $words) {
        if (($current.Length + $word.Length + 1) -gt $Width -and $current.Length -gt 0) {
            $lines += $current
            $current = $word
        } else {
            if ($current.Length -gt 0) { $current += ' ' }
            $current += $word
        }
    }
    if ($current.Length -gt 0) { $lines += $current }
    return $lines
}

# ============================================================
# TMDB API: Search for a movie
# ============================================================
function Search-TmdbMovie {
    param(
        [string]$Query,
        [string]$Year = $null,
        [switch]$Silent
    )
    $yearVal = ''
    if ($Year) { $yearVal = $Year }
    $params = Get-TmdbRequestParams -Path 'search/multi' -QueryParams @{
        query          = $Query
        language       = 'en-US'
        page           = '1'
        include_adult  = 'false'
    }
    try {
        $response = Invoke-RestMethod -Uri $params.Uri -Headers $params.Headers -Method Get -TimeoutSec 15
        $results = [System.Collections.Generic.List[PSCustomObject]]::new()
        if ($response.results) {
            foreach ($item in $response.results) {
                if ($item.media_type -eq 'person') { continue }
                if (-not $item.title -and $item.name) {
                    $item | Add-Member -NotePropertyName 'title' -NotePropertyValue $item.name -Force
                }
                if (-not $item.release_date -and $item.first_air_date) {
                    $item | Add-Member -NotePropertyName 'release_date' -NotePropertyValue $item.first_air_date -Force
                }
                if (-not $item.media_type) {
                    $item | Add-Member -NotePropertyName 'media_type' -NotePropertyValue 'movie' -Force
                }
                $results.Add($item)
            }
        }
        return @($results)
    } catch {
        $Script:LastApiError = $_.Exception.Message
        if (-not $Silent) {
            $Host.UI.WriteErrorLine("[API ERROR] Search failed: $_")
        }
        return @()
    }
}

# ============================================================
# TMDB API: Get full movie details by ID
# ============================================================
function Get-TmdbMovieDetails {
    param([int]$MovieId, [string]$MediaType = 'movie', [switch]$Silent)
    $apiPath = "movie/$MovieId"
    if ($MediaType -eq 'tv') {
        $apiPath = "tv/$MovieId"
    }
    $params = Get-TmdbRequestParams -Path $apiPath -QueryParams @{
        language = 'en-US'
    }
    try {
        $response = Invoke-RestMethod -Uri $params.Uri -Headers $params.Headers -Method Get -TimeoutSec 15
        if ($response) {
            if (-not $response.title -and $response.name) {
                $response | Add-Member -NotePropertyName 'title' -NotePropertyValue $response.name -Force
            }
            if (-not $response.release_date -and $response.first_air_date) {
                $response | Add-Member -NotePropertyName 'release_date' -NotePropertyValue $response.first_air_date -Force
            }
            if (-not $response.runtime -and $response.episode_run_time -and $response.episode_run_time.Count -gt 0) {
                $response | Add-Member -NotePropertyName 'runtime' -NotePropertyValue $response.episode_run_time[0] -Force
            }
        }
        return $response
    } catch {
        $Script:LastApiError = $_.Exception.Message
        if (-not $Silent) {
            $Host.UI.WriteErrorLine("[API ERROR] Fetch details failed: $_")
        }
        return $null
    }
}

# ============================================================
# TMDB API: Get similar movies
# ============================================================
function Get-TmdbSimilarMovies {
    param([int]$MovieId, [switch]$Silent)
    $params = Get-TmdbRequestParams -Path "movie/$MovieId/similar" -QueryParams @{
        language = 'en-US'
        page     = '1'
    }
    try {
        $response = Invoke-RestMethod -Uri $params.Uri -Headers $params.Headers -Method Get -TimeoutSec 15
        return @($response.results)
    } catch {
        $Script:LastApiError = $_.Exception.Message
        if (-not $Silent) {
            $Host.UI.WriteErrorLine("[API ERROR] Fetch similar failed: $_")
        }
        return @()
    }
}

# ============================================================
function Resolve-TmdbMovie {
    param([string]$FolderName, [switch]$ForceRefresh, [switch]$Silent, [switch]$Unattended)

    $parsed = Clean-MovieName $FolderName
    $title  = $parsed.Title
    $year   = $parsed.Year

    $Script:LastApiError = ''
    if ([string]::IsNullOrWhiteSpace($title)) {
        if (-not $Silent) { Write-Host "$($C.Red)  Could not extract a movie title from: $FolderName$($C.Rst)" }
        $Script:LastApiError = "Could not extract title from folder name"
        return $null
    }

    if (-not $Silent) {
        Write-Host "$($C.Dim)  Searching TMDB for: `"$title`"$(if ($year) { " ($year)" })...$($C.Rst)"
    }

    $results = @()
    if ($year) { $results = @(Search-TmdbMovie -Query $title -Year $year -Silent:$Silent) }
    if ($results.Count -eq 0) { $results = @(Search-TmdbMovie -Query $title -Silent:$Silent) }

    # Fallback: Strip trailing words one by one if no results were found for the full cleaned title
    if ($results.Count -eq 0) {
        $words = $title -split '\s+'
        while ($words.Count -gt 1 -and $results.Count -eq 0) {
            $words = $words[0..($words.Count - 2)]
            $fallbackTitle = $words -join ' '
            if ($year) { $results = @(Search-TmdbMovie -Query $fallbackTitle -Year $year -Silent:$Silent) }
            if ($results.Count -eq 0) { $results = @(Search-TmdbMovie -Query $fallbackTitle -Silent:$Silent) }
        }
    }

    $selectedId = $null
    $selectedType = 'movie'
    $topResult = $null
    $topTitle  = $null
    $isConfident = $false

    if ($results.Count -gt 0) {
        $topResult = $results[0]
        $topTitle  = $topResult.title
        if ($topTitle -and $title) {
            $nTop   = $topTitle.ToLower().Trim()
            $nQuery = $title.ToLower().Trim()
            if ($nTop -eq $nQuery -or $nTop.Contains($nQuery) -or $nQuery.Contains($nTop)) {
                $isConfident = $true
            }
        }
    } else {
        if ($Unattended -or $Silent) {
            if (-not $Silent) { Write-Host "$($C.Red)  No TMDB results found for: `"$title`"$($C.Rst)" }
            $Script:LastApiError = "No TMDB results found"
            return $null
        }
    }

    if ($results.Count -eq 1 -and -not $ForceRefresh) {
        # Only one result returned - auto-select it and bypass the prompt (unless user explicitly requested ForceRefresh)
        $selectedId = $topResult.id
        if ($topResult.media_type) { $selectedType = $topResult.media_type }
        if ($topResult.release_date -and $topResult.release_date.Length -ge 4) { $releaseYear = $topResult.release_date.Substring(0, 4) } else { $releaseYear = '????' }
        if (-not $Silent) { Write-Host "$($C.Dim)  Matched (only result): $($topResult.title) ($releaseYear)$($C.Rst)" }
    } elseif ($isConfident -and -not $ForceRefresh) {
        $selectedId = $topResult.id
        if ($topResult.media_type) { $selectedType = $topResult.media_type }
        if ($topResult.release_date -and $topResult.release_date.Length -ge 4) { $releaseYear = $topResult.release_date.Substring(0, 4) } else { $releaseYear = '????' }
        if (-not $Silent) { Write-Host "$($C.Dim)  Matched: $($topResult.title) ($releaseYear)$($C.Rst)" }
    } elseif ($Unattended) {
        # Auto-pick top result
        if ($results.Count -gt 0) {
            $selectedId = $topResult.id
            if ($topResult.media_type) { $selectedType = $topResult.media_type }
        } else {
            return $null
        }
    } else {
        $showCount = [Math]::Min(5, $results.Count)
        $manualQuery = ''
        while ($true) {
            # Clear host and draw the selection UI
            Clear-Host
            Write-Host ''
            Write-Host "  $($C.Cyn)$($C.Bld)  RESOLVE MOVIE MATCH$($C.Rst)  $($C.Dim)>  $FolderName$($C.Rst)"
            Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
            if ($results.Count -eq 0) {
                Write-Host "  $($C.Org)  No automatic TMDB results found for folder: `"$title`"$($C.Rst)"
                Write-Host "  $($C.Dim)  Press M for Manual Search to look up any title directly.$($C.Rst)"
                Write-Host ''
            } else {
                for ($i = 0; $i -lt $showCount; $i++) {
                    $r = $results[$i]
                    if ($r.release_date -and $r.release_date.Length -ge 4) { $rYear = $r.release_date.Substring(0, 4) } else { $rYear = '????' }
                    if ($r.overview -and $r.overview.Length -gt 80) {
                        $rOverview = $r.overview.Substring(0, 80) + '...'
                    } elseif ($r.overview) {
                        $rOverview = $r.overview
                    } else {
                        $rOverview = 'No description available'
                    }
                    Write-Host "  $($C.Cyn)$($i + 1)$($C.Rst) - $($C.Wht)$($r.title)$($C.Rst) $($C.Dim)($rYear)$($C.Rst)"
                    Write-Host "      $($C.Dim)$rOverview$($C.Rst)"
                }
            }
            Write-Host "$($C.Prp)  ──────────────────────────────────────────────────$($C.Rst)"
            $actions = @()
            if ($showCount -lt $results.Count) {
                $actions += "$($C.Cyn)[Mo]$($C.Rst)re"
            }
            $actions += "$($C.Cyn)[M]$($C.Rst)anual Search"
            $actions += "$($C.Cyn)[S]$($C.Rst)kip"
            $actions += "$($C.Cyn)[?]$($C.Rst) Help"
            $actions += "$($C.Cyn)[0]$($C.Rst) Cancel"
            Write-Host "  $($actions -join '  |  ')"
            Write-Host ''
            if ($showCount -gt 0) {
                $pick = Read-Host "  Select [1-$showCount]"
            } else {
                $pick = Read-Host "  Select option"
            }
            if ($null -eq $pick) {
                $Script:LastApiError = "Cancelled by user"
                Clear-Host
                return $null
            }
            $pickTrimmed = $pick.Trim().ToLower()
            # --- Manual Search ---
            if ($pickTrimmed -eq 'm' -or $pickTrimmed -eq 'manual' -or $pickTrimmed -eq 'manual search') {
                $manualCancelled = $false
                while ($true) {
                    Clear-Host
                    Write-Host ''
                    Write-Host "  $($C.Cyn)$($C.Bld)  MANUAL SEARCH$($C.Rst)  $($C.Dim)>  $FolderName$($C.Rst)"
                    Write-Host "  $($C.Prp)==========================================$($C.Rst)"
                    Write-Host "  $($C.Dim)  Enter any title to search TMDB directly. Enter 0 to go back.$($C.Rst)"
                    Write-Host ''
                    $mq = Read-Host '  Search query'
                    if ($null -eq $mq) { $manualCancelled = $true; break }
                    $mqTrim = $mq.Trim()
                    if ($mqTrim -eq '0') { $manualCancelled = $true; break }
                    if ([string]::IsNullOrWhiteSpace($mqTrim)) {
                        Write-Host "  $($C.Red)  Please enter a title to search, or 0 to go back.$($C.Rst)"
                        Start-Sleep -Milliseconds 1000
                        continue
                    }
                    $manualQuery = $mqTrim
                    Write-Host "  $($C.Dim)  Searching TMDB for: `"$manualQuery`"...$($C.Rst)"
                    $results = @(Search-TmdbMovie -Query $manualQuery -Silent:$Silent)
                    if ($results.Count -eq 0) {
                        Write-Host "  $($C.Red)  No TMDB results found for: `"$manualQuery`"$($C.Rst)"
                        Write-Host "  $($C.Dim)  Try a different title, or 0 to go back.$($C.Rst)"
                        Start-Sleep -Milliseconds 1600
                        continue
                    }
                    $showCount = [Math]::Min(10, $results.Count)
                    break
                }
                if ($manualCancelled) {
                    # Re-fetch the original auto-match list
                    $results = @()
                    if ($year) { $results = @(Search-TmdbMovie -Query $title -Year $year -Silent:$Silent) }
                    if ($results.Count -eq 0) { $results = @(Search-TmdbMovie -Query $title -Silent:$Silent) }
                    if ($results.Count -eq 0) {
                        $words = $title -split '\s+'
                        while ($words.Count -gt 1 -and $results.Count -eq 0) {
                            $words = $words[0..($words.Count - 2)]
                            $fallbackTitle = $words -join ' '
                            if ($year) { $results = @(Search-TmdbMovie -Query $fallbackTitle -Year $year -Silent:$Silent) }
                            if ($results.Count -eq 0) { $results = @(Search-TmdbMovie -Query $fallbackTitle -Silent:$Silent) }
                        }
                    }
                    if ($results.Count -eq 0) {
                        $Script:LastApiError = "No TMDB results found"
                        Clear-Host
                        return $null
                    }
                    $showCount = [Math]::Min(5, $results.Count)
                }
                continue
            }

            # --- Help ---
            if ($pickTrimmed -eq '?' -or $pickTrimmed -eq 'h' -or $pickTrimmed -eq 'help') {
                Show-HelpScreen -MenuName 'Match'
                continue
            }
            if ($pickTrimmed -eq '0') {
                $Script:LastApiError = "Cancelled by user"
                Clear-Host
                return $null
            }
            if ($pickTrimmed -eq 's' -or $pickTrimmed -eq 'skip') {
                $Script:LastApiError = "[info] Skipped by user"
                Clear-Host
                return $null
            }
            if ($pickTrimmed -eq 'mo' -or $pickTrimmed -eq 'more') {
                if ($showCount -lt $results.Count) {
                    $showCount = [Math]::Min($showCount + 5, $results.Count)
                } else {
                    Write-Host "$($C.Red)  No more results available.$($C.Rst)"
                    Start-Sleep -Milliseconds 600
                }
                continue
            }
            $pickNum = 0
            if ([int]::TryParse($pickTrimmed, [ref]$pickNum) -and $pickNum -ge 1 -and $pickNum -le $showCount) {
                $selObj = $results[$pickNum - 1]
                $selectedId = $selObj.id
                if ($selObj.media_type) { $selectedType = $selObj.media_type }
                Clear-Host
                break
            }
            Write-Host "$($C.Red)  Invalid selection. Try again.$($C.Rst)"
            Start-Sleep -Milliseconds 600
        }
    }

    if (-not $Silent) { Write-Host "$($C.Dim)  Fetching details...$($C.Rst)" }
    $details = Get-TmdbMovieDetails -MovieId $selectedId -MediaType $selectedType -Silent:$Silent
    if (-not $details) {
        if (-not $Silent) { Write-Host "$($C.Red)  Failed to fetch movie details from TMDB.$($C.Rst)" }
        return $null
    }
    return $details
}

# ============================================================
# CACHE: Load / Save
# ============================================================
function Load-Cache {
    if (Test-Path -LiteralPath $CacheFile) {
        try {
            $json = [System.IO.File]::ReadAllText($CacheFile)
            $obj = $json | ConvertFrom-Json
            $ht = @{}
            foreach ($prop in $obj.PSObject.Properties) { $ht[$prop.Name] = $prop.Value }
            return $ht
        } catch {
            $Host.UI.WriteErrorLine("[WARN] Cache file corrupted. Starting fresh.")
            return @{}
        }
    }
    return @{}
}

function Save-Cache {
    param([hashtable]$CacheData)
    try {
        $json = $CacheData | ConvertTo-Json -Depth 10
        $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText($CacheFile, $json, $utf8NoBom)
    } catch {
        $Host.UI.WriteErrorLine("[WARN] Failed to write cache file: $_")
    }
}

function Set-ScriptVariable {
    param(
        [string]$VarName,
        [int]$Value
    )
    $scriptPath = $PSCommandPath
    if (-not $scriptPath) {
        $scriptPath = $MyInvocation.ScriptName
    }
    if (-not $scriptPath) {
        $scriptPath = $script:MyInvocation.MyCommand.Definition
    }
    if (-not $scriptPath -or -not (Test-Path -LiteralPath $scriptPath)) {
        throw "Script path not found or not accessible."
    }
    try {
        $content = [System.IO.File]::ReadAllLines($scriptPath, [System.Text.Encoding]::UTF8)
        $pattern = "^\s*\`$$VarName\s*=\s*\d+(\s*#.*)?`$"
        $updated = $false
        for ($i = 0; $i -lt $content.Count; $i++) {
            if ($content[$i] -match $pattern) {
                $comment = ''
                if ($content[$i] -match '#.*$') {
                    $comment = "       " + $Matches[0]
                }
                $content[$i] = "`$$VarName = $Value$comment"
                $updated = $true
                break
            }
        }
        if ($updated) {
            [System.IO.File]::WriteAllLines($scriptPath, $content, (New-Object System.Text.UTF8Encoding $true))
        } else {
            throw "Variable `$$VarName not found in script file."
        }
    } catch {
        throw
    }
}

# ============================================================
# DISPLAY: Show movie details (console)
# ============================================================
function Show-MovieDetails {
    param($Details)
    if (-not $Details) { return }

    if ($Details.title) { $movieTitle = $Details.title } else { $movieTitle = 'Unknown' }
    if ($Details.tagline) { $tagline = $Details.tagline } else { $tagline = '' }
    if ($Details.release_date) { $releaseDate = $Details.release_date } else { $releaseDate = '' }
    if ($Details.runtime) { $runtime = [int]$Details.runtime } else { $runtime = 0 }
    if ($Details.overview) { $overview = $Details.overview } else { $overview = 'No synopsis available.' }
    if ($null -ne $Details.vote_average) { $voteAvg = [Math]::Round([double]$Details.vote_average, 1) } else { $voteAvg = 0 }
    if ($null -ne $Details.vote_count) { $voteCount = [int]$Details.vote_count } else { $voteCount = 0 }
    if ($null -ne $Details.budget) { $budget = [long]$Details.budget } else { $budget = 0 }
    if ($null -ne $Details.revenue) { $revenue = [long]$Details.revenue } else { $revenue = 0 }

    if ($releaseDate.Length -ge 4) { $year = $releaseDate.Substring(0, 4) } else { $year = '????' }
    $runtimeStr = Format-Runtime $runtime
    $starBar = Format-StarRating $voteAvg

    $genres = ''
    if ($Details.genres) {
        $genreNames = @()
        foreach ($g in $Details.genres) { if ($g.name) { $genreNames += $g.name } }
        $genres = $genreNames -join ', '
    }
    if ([string]::IsNullOrWhiteSpace($genres)) { $genres = 'N/A' }

    $collection = ''
    if ($Details.belongs_to_collection -and $Details.belongs_to_collection.name) {
        $collection = $Details.belongs_to_collection.name
    }

    $budgetStr  = Format-Currency $budget
    $revenueStr = Format-Currency $revenue

    $wrappedOverview = Get-WrappedText $overview 60

    # Watched / Queued status
    $watchedStr = ''
    if ($Details.watched -eq $true) { $watchedStr = "  $($C.Grn)[WATCHED]$($C.Rst)" }
    $queuedStr = ''
    if ($Details.queued -eq $true)  { $queuedStr  = "  $($C.Ylw)[IN QUEUE]$($C.Rst)" }

    Write-Host ''
    Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
    Write-Host "  $($C.Bld)$($C.Wht)$($movieTitle.ToUpper())$($C.Rst)$watchedStr$queuedStr"
    if ($tagline) { Write-Host "  $($C.Dim)`"$tagline`"$($C.Rst)" }
    Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
    Write-Host ''
    Write-Host "  $($C.Cyn)Year:       $($C.Wht)$year$($C.Rst)"
    Write-Host "  $($C.Cyn)Runtime:    $($C.Wht)$runtimeStr$($C.Rst)"
    Write-Host "  $($C.Cyn)Genres:     $($C.Wht)$genres$($C.Rst)"
    Write-Host "  $($C.Cyn)Rating:     $starBar $($C.Wht)$voteAvg/10$($C.Rst) $($C.Dim)($($voteCount.ToString('N0')) votes)$($C.Rst)"
    if ($budgetStr)  { Write-Host "  $($C.Cyn)Budget:     $($C.Wht)$budgetStr$($C.Rst)" }
    if ($revenueStr) { Write-Host "  $($C.Cyn)Revenue:    $($C.Wht)$revenueStr$($C.Rst)" }
    if ($collection) { Write-Host "  $($C.Cyn)Collection: $($C.Grn)$collection$($C.Rst)" }
    Write-Host ''
    Write-Host "  $($C.Cyn)Synopsis:$($C.Rst)"
    foreach ($line in $wrappedOverview) { Write-Host "  $($C.Wht)$line$($C.Rst)" }
    Write-Host ''
    Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
}

function Show-MoviePoster {
    param(
        [Parameter(Mandatory)]
        [string]$PosterUrl,

        [Parameter(Mandatory)]
        [string]$MovieTitle
    )

    if ([string]::IsNullOrWhiteSpace($PosterUrl)) {
        Write-Host "  $($C.Dim)  No poster available for '$MovieTitle'.$($C.Rst)"
        Start-Sleep -Milliseconds 1200
        return
    }

    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    $tempPath = Join-Path $env:TEMP "movie_poster_$(Get-Random).jpg"
    try {
        Invoke-WebRequest -Uri $PosterUrl -OutFile $tempPath -UseBasicParsing
    } catch {
        Write-Host "  $($C.Red)  Failed to download poster image: $_$($C.Rst)"
        Start-Sleep -Milliseconds 1500
        return
    }

    try {
        $image = [System.Drawing.Image]::FromFile($tempPath)
    } catch {
        Write-Host "  $($C.Red)  Failed to load poster image: $_$($C.Rst)"
        Remove-Item $tempPath -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 1500
        return
    }

    $form = New-Object System.Windows.Forms.Form
    $form.Text = $MovieTitle
    $form.StartPosition = 'CenterScreen'
    $form.FormBorderStyle = 'FixedSingle'
    $form.MaximizeBox = $false
    $form.Width  = $image.Width + 16
    $form.Height = $image.Height + 39

    $pictureBox = New-Object System.Windows.Forms.PictureBox
    $pictureBox.Image = $image
    $pictureBox.SizeMode = 'Zoom'
    $pictureBox.Dock = 'Fill'

    $form.Controls.Add($pictureBox)
    $form.Add_FormClosed({
        $image.Dispose()
        Remove-Item $tempPath -Force -ErrorAction SilentlyContinue
    })

    $form.ShowDialog() | Out-Null
}

# ============================================================
# DISPLAY: Format movie details for markdown export
# ============================================================
function Format-MovieMarkdown {
    param($Details, [string]$Number, [string]$FolderName)
    if (-not $Details) { return "## $Number - $FolderName`n`n*No TMDB data available.*`n" }

    if ($Details.title) { $movieTitle = $Details.title } else { $movieTitle = 'Unknown' }
    if ($Details.tagline) { $tagline = $Details.tagline } else { $tagline = '' }
    if ($Details.release_date) { $releaseDate = $Details.release_date } else { $releaseDate = '' }
    if ($Details.runtime) { $runtime = [int]$Details.runtime } else { $runtime = 0 }
    if ($Details.overview) { $overview = $Details.overview } else { $overview = 'No synopsis available.' }
    if ($null -ne $Details.vote_average) { $voteAvg = [Math]::Round([double]$Details.vote_average, 1) } else { $voteAvg = 0 }
    if ($null -ne $Details.vote_count) { $voteCount = [int]$Details.vote_count } else { $voteCount = 0 }
    if ($null -ne $Details.budget) { $budget = [long]$Details.budget } else { $budget = 0 }
    if ($null -ne $Details.revenue) { $revenue = [long]$Details.revenue } else { $revenue = 0 }

    if ($releaseDate.Length -ge 4) { $year = $releaseDate.Substring(0, 4) } else { $year = '????' }
    $runtimeStr = Format-Runtime $runtime

    $genres = 'N/A'
    if ($Details.genres) {
        $gn = @(); foreach ($g in $Details.genres) { if ($g.name) { $gn += $g.name } }
        if ($gn.Count -gt 0) { $genres = $gn -join ', ' }
    }

    $collection = ''
    if ($Details.belongs_to_collection -and $Details.belongs_to_collection.name) {
        $collection = $Details.belongs_to_collection.name
    }

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("## $Number - $movieTitle ($year)")
    if ($tagline) { $lines.Add("**Tagline:** `"$tagline`"") }
    $lines.Add('')
    $lines.Add("- **Folder:** $FolderName")
    $lines.Add("- **Year:** $year")
    $lines.Add("- **Runtime:** $runtimeStr")
    $lines.Add("- **Genres:** $genres")

    $filledStars = [Math]::Max(0, [Math]::Min(5, [Math]::Round($voteAvg / 2)))
    $emptyStars  = 5 - $filledStars
    $starStr = ([string]::new([char]0x2605, $filledStars)) + ([string]::new([char]0x2606, $emptyStars))
    $lines.Add("- **Rating:** $starStr $voteAvg/10 ($($voteCount.ToString('N0')) votes)")

    if ($budget -gt 0)  { $lines.Add("- **Budget:** $(Format-Currency $budget)") }
    if ($revenue -gt 0) { $lines.Add("- **Revenue:** $(Format-Currency $revenue)") }
    if ($collection)     { $lines.Add("- **Collection:** $collection") }
    $lines.Add('')
    $lines.Add("> $overview")
    $lines.Add('')

    return ($lines -join "`n")
}

# ============================================================
# DISPLAY: Progress bar
# ============================================================
function Show-ProgressBar {
    param([int]$Current, [int]$Total, [string]$Label = '')
    if ($Total -gt 0) { $pct = [Math]::Floor(($Current / $Total) * 100) } else { $pct = 0 }
    $barWidth = 30
    $filled = [Math]::Floor(($Current / [Math]::Max(1, $Total)) * $barWidth)
    $empty  = $barWidth - $filled
    $bar = ([string]::new([char]0x2588, $filled)) + ([string]::new([char]0x2591, $empty))
    $text = "  [$bar] $pct% ($Current/$Total)"
    if ($Label) { $text += " - $Label" }
    
    # Get safe console width to avoid wrapping
    $maxWidth = 119
    try {
        if ($Host.UI.RawUI.WindowSize.Width -gt 10) {
            $maxWidth = $Host.UI.RawUI.WindowSize.Width - 1
        }
    } catch {}
    
    # Pad or truncate to fit exactly in one line without wrapping
    $paddedText = $text
    if ($paddedText.Length -lt $maxWidth) {
        $paddedText = $paddedText.PadRight($maxWidth)
    } else {
        $paddedText = $paddedText.Substring(0, $maxWidth)
    }
    
    Write-Host "`r$paddedText" -NoNewline
}

# ============================================================
# DISPLAY: Startup dashboard
# ============================================================
function Show-StartupDashboard {
    param([int]$TotalMovies, [hashtable]$CacheData, [System.Collections.Generic.List[PSCustomObject]]$AllEntries)

    while ($true) {
        $cachedCount = 0
        if ($null -ne $AllEntries) {
            foreach ($e in $AllEntries) {
                if ($e.RelPath -and $CacheData.ContainsKey($e.RelPath)) { $cachedCount++ }
            }
        }
        if ($TotalMovies -gt 0) { $cachedPct = [Math]::Round(($cachedCount / $TotalMovies) * 100) } else { $cachedPct = 0 }
        $uncachedCount = $TotalMovies - $cachedCount
        if ($TotalMovies -gt 0) { $uncachedPct = [Math]::Round(($uncachedCount / $TotalMovies) * 100) } else { $uncachedPct = 0 }
        $watchedCount = 0
        $queueCount   = 0
        foreach ($val in $CacheData.Values) {
            if ($val.watched -eq $true) { $watchedCount++ }
            if ($val.queued -eq $true)  { $queueCount++ }
        }

        # Compute orphaned (missing) movies
        $missingCount = 0
        if ($null -ne $AllEntries) {
            $currentPaths = @{}
            foreach ($e in $AllEntries) {
                if ($e.RelPath) { $currentPaths[$e.RelPath] = $true }
            }
            foreach ($key in $CacheData.Keys) {
                if ($key.StartsWith('__config_')) { continue }
                if (-not $currentPaths.ContainsKey($key)) { $missingCount++ }
            }
        }

        $cacheSaved = 'Never'
        if (Test-Path -LiteralPath $CacheFile) {
            $lastMod = (Get-Item -LiteralPath $CacheFile).LastWriteTime
            $cacheSaved = $lastMod.ToString('yyyy-MM-dd HH:mm:ss')
        }

        # Pluralization
        if ($TotalMovies -eq 1) { $totalWord = 'movie' } else { $totalWord = 'movies' }
        if ($watchedCount -eq 1) { $watchedWord = 'movie' } else { $watchedWord = 'movies' }
        if ($queueCount -eq 1) { $queueWord = 'movie' } else { $queueWord = 'movies' }
        if ($missingCount -eq 1) { $missingWord = 'movie' } else { $missingWord = 'movies' }

        Clear-Host
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  MOVIE INFO BROWSER$($C.Rst)                        $($C.Dim)v1.2$($C.Rst)"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Cyn)  Library:    $($C.Wht)$TotalMovies $totalWord found$($C.Rst)"
        Write-Host "  $($C.Cyn)  Cached:     $($C.Wht)$cachedCount / $TotalMovies ($cachedPct%)$($C.Rst)"
        Write-Host "  $($C.Cyn)  Uncached:   $($C.Wht)$uncachedCount ($uncachedPct%)$($C.Rst)"
        if ($missingCount -gt 0) {
            Write-Host "  $($C.Cyn)  Missing:    $($C.Org)$missingCount $missingWord no longer in library$($C.Rst)"
        } else {
            Write-Host "  $($C.Cyn)  Missing:    $($C.Dim)0$($C.Rst)"
        }
        Write-Host "  $($C.Cyn)  Watched:    $($C.Wht)$watchedCount $watchedWord$($C.Rst)"
        Write-Host "  $($C.Cyn)  Queue:      $($C.Wht)$queueCount $queueWord$($C.Rst)"
        Write-Host "  $($C.Cyn)  Last Cache`n    Write:      $($C.Wht)$cacheSaved$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Dim)  Tip: Drag & drop a MIB_*.json list export here`n         to import it.$($C.Rst)"
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''
        # Prompt and input share one line so typed input can never overwrite the prompt text
        Write-Host -NoNewline "  $($C.Dim)Press Enter to continue  |  $($C.Cyn)[0]$($C.Rst) Exit  "
        $dashInput = Read-Host
        if ($null -eq $dashInput -or [string]::IsNullOrWhiteSpace($dashInput)) {
            return 'continue'
        }
        $trimmed = $dashInput.Trim()
        if ($trimmed -eq '0') {
            return 'exit'
        }
        $dashDrop = Get-DroppedJsonPath $dashInput
        if ($dashDrop) {
            return "import:$dashDrop"
        }

        Write-Host "  Invalid option: `"$trimmed`"" -ForegroundColor Red
        Start-Sleep -Milliseconds 800
    }
}

# ============================================================
# DISPLAY: Full help screen
# ============================================================
function Show-HelpScreen {
    param([string]$MenuName = 'Main')

    while ($true) {
        Clear-Host
        Write-Host ''
        
        switch ($MenuName) {
            'Main' {
                Write-Host "  $($C.Cyn)$($C.Bld)  HELP - MOVIE LIST & NAVIGATION$($C.Rst)"
                Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)MOVIE LIST COMMANDS$($C.Rst)"
                Write-Host "  $($C.Prp)───────────────────$($C.Rst)"
                Write-Host "  $($C.Cyn)#$($C.Rst)          Select a movie by its number"
                Write-Host "  $($C.Cyn)N / P$($C.Rst)      Next / Previous page"
                Write-Host "  $($C.Cyn)First$($C.Rst)      Go to the first page"
                Write-Host "  $($C.Cyn)Last$($C.Rst)       Go to the last page"
                Write-Host "  $($C.Cyn)M$($C.Rst)          Toggle multi-select mode"
                Write-Host "  $($C.Cyn)F$($C.Rst)          Open filter menu"
                Write-Host "  $($C.Cyn)E$($C.Rst)          Export movie info (batch export to .md)"
                Write-Host "  $($C.Cyn)Q / Queue$($C.Rst)  View your watch queue"
                Write-Host "  $($C.Cyn)W / Watched$($C.Rst) View your watched list"
                Write-Host "  $($C.Cyn)So / Sort$($C.Rst)  Change sort order"
                Write-Host "  $($C.Cyn)R / Rand$($C.Rst)   Random movie picker"
                Write-Host "  $($C.Cyn)St / Stats$($C.Rst) Library statistics dashboard"
                Write-Host "  $($C.Cyn)Se / Set$($C.Rst)   Settings (cache & thread count configuration)"
                Write-Host "  $($C.Cyn)? / H$($C.Rst)      This help screen"
                Write-Host "  $($C.Cyn)0$($C.Rst)          Clear Filter (if active) / Main Menu / Exit"
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)MULTI-SELECT COMMANDS$($C.Rst)"
                Write-Host "  $($C.Prp)─────────────────────$($C.Rst)"
                Write-Host "  $($C.Cyn)#$($C.Rst)          Toggle movie selection (ranges: 2-8, mixed: 1,3-5,9; always ordered ascending)"
                Write-Host "  $($C.Cyn)Go$($C.Rst)         Confirm and view all selected movies"
                Write-Host "  $($C.Cyn)E$($C.Rst)          Export info for selected movies to markdown"
                Write-Host "  $($C.Cyn)Q$($C.Rst)          Toggle watch queue for all selected movies"
                Write-Host "  $($C.Cyn)W$($C.Rst)          Toggle watched status for all selected movies"
                Write-Host "  $($C.Cyn)N / P$($C.Rst)      Navigate pages (selections persist)"
                Write-Host "  $($C.Cyn)0$($C.Rst)          Cancel and clear selections"
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)LIST IMPORT (DRAG & DROP)$($C.Rst)"
                Write-Host "  $($C.Prp)──────────────────────────$($C.Rst)"
                Write-Host "  Drag & drop a MIB_*.json list export onto this window at almost any"
                Write-Host "  prompt to open the import screen."
            }
            'Details' {
                Write-Host "  $($C.Cyn)$($C.Bld)  HELP - MOVIE DETAILS SCREEN$($C.Rst)"
                Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)MOVIE DETAIL COMMANDS$($C.Rst)"
                Write-Host "  $($C.Prp)─────────────────────$($C.Rst)"
                Write-Host "  $($C.Cyn)Re$($C.Rst)         Refresh movie data from TMDB"
                Write-Host "  $($C.Cyn)W$($C.Rst)          Toggle watched status"
                Write-Host "  $($C.Cyn)Q$($C.Rst)          Toggle watch queue status"
                Write-Host "  $($C.Cyn)S / Sim$($C.Rst)    Show similar movies"
                Write-Host "  $($C.Cyn)Po / Poster$($C.Rst) Display movie poster in a popup window"
                Write-Host "  $($C.Cyn)Ra / Rand$($C.Rst)  Pick another random movie"
                Write-Host "  $($C.Cyn)P / Play$($C.Rst)   Play movie with system default player (with post-play menu)"
                Write-Host "  $($C.Cyn)? / H$($C.Rst)      This help screen"
                Write-Host "  $($C.Cyn)0$($C.Rst)          Back to movie list"
            }
            'Settings' {
                Write-Host "  $($C.Cyn)$($C.Bld)  HELP - SETTINGS MENU$($C.Rst)"
                Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)SETTINGS SCREEN$($C.Rst)"
                Write-Host "  $($C.Prp)───────────────$($C.Rst)"
                Write-Host "  $($C.Cyn)1$($C.Rst)          Clear ALL cache (movies marked watched/queued are kept)"
                Write-Host "  $($C.Cyn)2$($C.Rst)          Clear cache for specific movie(s) - supports invert [I]"
                Write-Host "  $($C.Cyn)3$($C.Rst)          Delete cache entries for missing movies (entire entry,"
                Write-Host "             including any watched/queued flags - use C in the Queue or"
                Write-Host "             Watched views instead if you only want to clear flags)"
                Write-Host "  $($C.Cyn)4 / E$($C.Rst)      Export watched/queued list to a portable .json file"
                Write-Host "  $($C.Cyn)5$($C.Rst)          View cached movies list"
                Write-Host "  $($C.Cyn)6$($C.Rst)          Re-match a cached movie (choose different TMDB result)"
                Write-Host "  $($C.Cyn)7$($C.Rst)          Change list render delay (ms) [default: 1]"
                Write-Host "  $($C.Cyn)8$($C.Rst)          Change page size (movies per page) [default: 45]"
                Write-Host "  $($C.Cyn)9$($C.Rst)          Change TMDB API query batch delay (ms) [default: 25]"
                Write-Host "  $($C.Cyn)10$($C.Rst)         Change scanning thread count [default: 4]"
                Write-Host "             Note: Set ThreadCount to 1 to run sequentially. Recommended"
                Write-Host "             on single-core systems to avoid context-switching overhead."
                Write-Host "  $($C.Cyn)I$($C.Rst)          Import watched/queued list from a .json file"
                Write-Host "             Supports Full import (options 1-3) and Library-only import (options 6-8)"
                Write-Host "  $($C.Cyn)? / H$($C.Rst)      This help screen"
                Write-Host "  $($C.Cyn)0$($C.Rst)          Back to movie list"
            }
            'Queue' {
                Write-Host "  $($C.Cyn)$($C.Bld)  HELP - WATCH QUEUE$($C.Rst)"
                Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)WATCH QUEUE SCREEN$($C.Rst)"
                Write-Host "  $($C.Prp)──────────────────$($C.Rst)"
                Write-Host "  $($C.Cyn)#$($C.Rst)          Remove movie(s) by number (multi: '1 3 5' or '1,3,5')"
                Write-Host "  $($C.Cyn)I / Inv. Removal$($C.Rst) Keep only the selected numbers, remove the rest (enter 0 to cancel)"
                Write-Host "  $($C.Cyn)X / Clear$($C.Rst)  Clear the entire queue (confirmation required)"
                Write-Host "  $($C.Cyn)C$($C.Rst)          Clear missing movies (only clears the queue flag -"
                Write-Host "             cache entries and metadata are kept)"
                Write-Host "  $($C.Cyn)? / H$($C.Rst)      This help screen"
                Write-Host "  $($C.Cyn)0$($C.Rst)          Back to movie list"
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)LIST IMPORT (DRAG & DROP)$($C.Rst)"
                Write-Host "  $($C.Prp)──────────────────────────$($C.Rst)"
                Write-Host "  Drag & drop a MIB_*.json list export file onto this window to import."
            }
            'Watched' {
                Write-Host "  $($C.Cyn)$($C.Bld)  HELP - WATCHED LIST$($C.Rst)"
                Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)WATCHED LIST SCREEN$($C.Rst)"
                Write-Host "  $($C.Prp)───────────────────$($C.Rst)"
                Write-Host "  $($C.Cyn)#$($C.Rst)          Unwatch movie(s) by number (multi: '1 3 5' or '1,3,5')"
                Write-Host "  $($C.Cyn)I / Inv. Removal$($C.Rst) Keep only the selected numbers, unwatch the rest (enter 0 to cancel)"
                Write-Host "  $($C.Cyn)X / Clear$($C.Rst)  Clear the entire watched list (confirmation required)"
                Write-Host "  $($C.Cyn)C$($C.Rst)          Unwatch missing movies (only clears the watched flag -"
                Write-Host "             cache entries and metadata are kept)"
                Write-Host "  $($C.Cyn)? / H$($C.Rst)      This help screen"
                Write-Host "  $($C.Cyn)0$($C.Rst)          Back to movie list"
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)LIST IMPORT (DRAG & DROP)$($C.Rst)"
                Write-Host "  $($C.Prp)──────────────────────────$($C.Rst)"
                Write-Host "  Drag & drop a MIB_*.json list export file onto this window to import."
            }
            'Match' {
                Write-Host "  $($C.Cyn)$($C.Bld)  HELP - MOVIE MATCH RESOLUTION$($C.Rst)"
                Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)MOVIE MATCH RESOLUTION$($C.Rst)"
                Write-Host "  $($C.Prp)────────────────────────$($C.Rst)"
                Write-Host "  $($C.Cyn)#$($C.Rst)          Select movie from options list"
                Write-Host "  $($C.Cyn)Mo$($C.Rst)         Show more results (next page)"
                Write-Host "  $($C.Cyn)M$($C.Rst)          Manual Search - type any title to search TMDB directly"
                Write-Host "             (in the search box only a bare 0 goes back; any other text is searched)"
                Write-Host "  $($C.Cyn)S$($C.Rst)          Skip movie (continue batch, logged as [info])"
                Write-Host "  $($C.Cyn)? / H$($C.Rst)      This help screen"
                Write-Host "  $($C.Cyn)0$($C.Rst)          Cancel (abort batch processing)"
            }
        }

        Write-Host ''
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''
        $helpInput = Read-Host '  Press Enter to go back'
        if ($null -eq $helpInput -or [string]::IsNullOrWhiteSpace($helpInput) -or $helpInput.Trim() -eq '0') {
            break
        }
        Write-Host "  $($C.Red)Invalid input. Press Enter to go back.$($C.Rst)"
        Start-Sleep -Milliseconds 800
    }
}

# ============================================================
# DISPLAY: Statistics dashboard
# ============================================================
function Show-Statistics {
    param(
        [System.Collections.Generic.List[PSCustomObject]]$AllEntries,
        [hashtable]$CacheData
    )

    while ($true) {
        Clear-Host
    $totalMovies  = $AllEntries.Count
    $cachedCount  = 0
    $watchedCount = 0
    $queueCount   = 0
    $totalRuntime = 0
    $genreMap     = @{}
    $ratings      = @()
    $years        = @()

    $longestMovie  = $null
    $shortestMovie = $null

    foreach ($entry in $AllEntries) {
        $rel = $entry.RelPath
        if (-not $CacheData.ContainsKey($rel)) { continue }
        $d = $CacheData[$rel]
        $cachedCount++

        if ($d.watched -eq $true) { $watchedCount++ }
        if ($d.queued -eq $true)  { $queueCount++ }

        $titleVal = $rel
        if ($d.title) { $titleVal = $d.title }

        if ($d.runtime -and [int]$d.runtime -gt 0) {
            $rtVal = [int]$d.runtime
            $totalRuntime += $rtVal
            $mObj = [PSCustomObject]@{
                Title   = $titleVal
                Runtime = $rtVal
            }
            if ($null -eq $longestMovie -or $rtVal -gt $longestMovie.Runtime) { $longestMovie = $mObj }
            if ($null -eq $shortestMovie -or $rtVal -lt $shortestMovie.Runtime) { $shortestMovie = $mObj }
        }

        if ($null -ne $d.vote_average -and [double]$d.vote_average -gt 0) {
            $ratings += [PSCustomObject]@{
                Title  = $titleVal
                Rating = [double]$d.vote_average
            }
        }

        if ($d.release_date -and $d.release_date.Length -ge 4) {
            $yr = 0
            if ([int]::TryParse($d.release_date.Substring(0, 4), [ref]$yr) -and $yr -gt 1800) {
                $years += [PSCustomObject]@{
                    Title = $titleVal
                    Year  = $yr
                }
            }
        }

        if ($d.genres) {
            foreach ($g in $d.genres) {
                if ($g.name) {
                    if (-not $genreMap.ContainsKey($g.name)) { $genreMap[$g.name] = 0 }
                    $genreMap[$g.name]++
                }
            }
        }
    }

    if ($totalMovies -gt 0) { $cachedPct = [Math]::Round(($cachedCount / $totalMovies) * 100) } else { $cachedPct = 0 }
    $uncachedCount = $totalMovies - $cachedCount
    if ($totalMovies -gt 0) { $uncachedPct = [Math]::Round(($uncachedCount / $totalMovies) * 100) } else { $uncachedPct = 0 }
    
    # Compute orphaned (missing) movies
    $missingCount = 0
    $currentPaths = @{}
    foreach ($e in $AllEntries) {
        if ($e.RelPath) { $currentPaths[$e.RelPath] = $true }
    }
    foreach ($key in $CacheData.Keys) {
        if ($key.StartsWith('__config_')) { continue }
        if (-not $currentPaths.ContainsKey($key)) { $missingCount++ }
    }

    if ($cachedCount -eq 1) { $statCachedWord = 'cached movie' } else { $statCachedWord = 'cached movies' }
    if ($missingCount -eq 1) { $statMissingWord = 'movie' } else { $statMissingWord = 'movies' }

    Write-Host ''
    Write-Host "  $($C.Cyn)$($C.Bld)  LIBRARY STATISTICS$($C.Rst)        $($C.Dim)Based on $cachedCount/$totalMovies $statCachedWord$($C.Rst)"
    Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
    Write-Host ''
    Write-Host "  $($C.Cyn)Total Movies:   $($C.Wht)$totalMovies$($C.Rst)"
    Write-Host "  $($C.Cyn)Cached:         $($C.Wht)$cachedCount ($cachedPct%)$($C.Rst)"
    Write-Host "  $($C.Cyn)Uncached:       $($C.Wht)$uncachedCount ($uncachedPct%)$($C.Rst)"
    if ($missingCount -gt 0) {
        Write-Host "  $($C.Cyn)Missing:        $($C.Org)$missingCount $statMissingWord no longer in library$($C.Rst)"
    } else {
        Write-Host "  $($C.Cyn)Missing:        $($C.Dim)0$($C.Rst)"
    }
    Write-Host "  $($C.Cyn)Watched:        $($C.Wht)$watchedCount$($C.Rst)"
    Write-Host "  $($C.Cyn)Unwatched:      $($C.Wht)$($cachedCount - $watchedCount)$($C.Rst)"
    Write-Host "  $($C.Cyn)In Queue:       $($C.Wht)$queueCount$($C.Rst)"
    Write-Host ''

    # Genre breakdown
    if ($genreMap.Count -gt 0) {
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host "  $($C.Cyn)$($C.Bld)GENRE BREAKDOWN$($C.Rst)"
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"

        $sortedGenres = $genreMap.GetEnumerator() | Sort-Object Value -Descending
        $maxGenreCount = ($sortedGenres | Select-Object -First 1).Value
        $barMaxWidth = 25

        # Find max genre label width dynamically
        $maxGenreLen = 14
        foreach ($gName in $genreMap.Keys) {
            if ($gName.Length -gt $maxGenreLen) { $maxGenreLen = $gName.Length }
        }

        foreach ($gEntry in $sortedGenres) {
            $gName  = $gEntry.Key
            $gCount = $gEntry.Value
            if ($cachedCount -gt 0) { $gPct = [Math]::Round(($gCount / $cachedCount) * 100) } else { $gPct = 0 }
            if ($maxGenreCount -gt 0) { $barLen = [Math]::Max(1, [Math]::Round(($gCount / $maxGenreCount) * $barMaxWidth)) } else { $barLen = 0 }
            $barFull  = [string]::new([char]0x2588, $barLen)
            $barEmpty = [string]::new([char]0x2591, $barMaxWidth - $barLen)
            $label = $gName.PadRight($maxGenreLen + 2)
            Write-Host "  $($C.Wht)$label$($C.Grn)$barFull$($C.Dim)$barEmpty$($C.Rst) $($C.Wht)$gCount$($C.Rst) $($C.Dim)($gPct%)$($C.Rst)"
        }
        Write-Host ''
    }

    # Ratings
    if ($ratings.Count -gt 0) {
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host "  $($C.Cyn)$($C.Bld)RATINGS$($C.Rst)"
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        $avgRating = ($ratings | Measure-Object -Property Rating -Average).Average
        $highest   = $ratings | Sort-Object Rating -Descending | Select-Object -First 1
        $lowest    = $ratings | Sort-Object Rating | Select-Object -First 1
        Write-Host "  $($C.Cyn)Average Rating: $($C.Wht)$([Math]::Round($avgRating, 1)) / 10$($C.Rst)"
        Write-Host "  $($C.Cyn)Highest Rated:  $($C.Wht)$($highest.Title) ($([Math]::Round($highest.Rating, 1)))$($C.Rst)"
        Write-Host "  $($C.Cyn)Lowest Rated:   $($C.Wht)$($lowest.Title) ($([Math]::Round($lowest.Rating, 1)))$($C.Rst)"
        Write-Host ''
    }

    # Timeline
    if ($years.Count -gt 0) {
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host "  $($C.Cyn)$($C.Bld)TIMELINE$($C.Rst)"
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        $oldest = $years | Sort-Object Year | Select-Object -First 1
        $newest = $years | Sort-Object Year -Descending | Select-Object -First 1
        Write-Host "  $($C.Cyn)Oldest Film:    $($C.Wht)$($oldest.Title) ($($oldest.Year))$($C.Rst)"
        Write-Host "  $($C.Cyn)Newest Film:    $($C.Wht)$($newest.Title) ($($newest.Year))$($C.Rst)"
        if ($totalRuntime -gt 0) {
            $days  = [Math]::Floor($totalRuntime / 1440)
            $hours = [Math]::Floor(($totalRuntime % 1440) / 60)
            $mins  = $totalRuntime % 60
            $rtStr = ''
            if ($days -gt 0)  { $rtStr += "${days}d " }
            if ($hours -gt 0) { $rtStr += "${hours}h " }
            $rtStr += "${mins}m"
            Write-Host "  $($C.Cyn)Total Runtime:  $($C.Wht)$rtStr$($C.Rst)"
            if ($null -ne $longestMovie) {
                Write-Host "  $($C.Cyn)Longest Film:   $($C.Wht)$($longestMovie.Title) ($(Format-Runtime $longestMovie.Runtime))$($C.Rst)"
            }
            if ($null -ne $shortestMovie) {
                Write-Host "  $($C.Cyn)Shortest Film:  $($C.Wht)$($shortestMovie.Title) ($(Format-Runtime $shortestMovie.Runtime))$($C.Rst)"
            }
        }
        Write-Host ''
    }

    if ($cachedCount -lt $totalMovies) {
        Write-Host "  $($C.Dim)  Run a full scan [E] to get complete stats.$($C.Rst)"
        Write-Host ''
    }

    Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
    Write-Host ''
        if ($cachedCount -lt $totalMovies) {
            Write-Host "  $($C.Cyn)[E]$($C.Rst) Run full scan  |  $($C.Cyn)[0]$($C.Rst) Back to list"
        } else {
            Write-Host "  $($C.Dim)[E] Run full scan (all movies cached)$($C.Rst)  |  $($C.Cyn)[0]$($C.Rst) Back to list"
        }
        Write-Host ''
        $statsInput = Read-Host '  Enter choice'
        if ($null -eq $statsInput) { return 'none' }
        $statsTrimmed = $statsInput.Trim()
        if ($statsTrimmed -eq '0') { return 'none' }
        if ($statsTrimmed -ieq 'e') {
            if ($cachedCount -ge $totalMovies) {
                Write-Host "  $($C.Dim)  All movies are already cached.$($C.Rst)"
                Start-Sleep -Milliseconds 1000
                continue
            }
            return 'run-export'
        }

        Write-Host "  $($C.Red)Invalid option: `"$statsTrimmed`".$($C.Rst)"
        Start-Sleep -Milliseconds 1000
    }
}

# ============================================================
# DISPLAY: Watch queue
# ============================================================
function Show-QueueView {
    param(
        [System.Collections.Generic.List[PSCustomObject]]$AllEntries,
        [hashtable]$CacheData
    )

    while ($true) {
        Clear-Host
        $existingPaths = @{}
        foreach ($entry in $AllEntries) {
            if ($entry.RelPath) { $existingPaths[$entry.RelPath] = $true }
        }

        $queueItems = [System.Collections.Generic.List[PSCustomObject]]::new()
        $totalQueueRuntime = 0

        foreach ($key in $CacheData.Keys) {
            $d = $CacheData[$key]
            if ($d.queued -ne $true) { continue }

            if ($d.title) { $title = $d.title } else { $title = $key }
            if ($d.release_date -and $d.release_date.Length -ge 4) { $year = $d.release_date.Substring(0, 4) } else { $year = '????' }
            if ($d.runtime) { $runtime = [int]$d.runtime } else { $runtime = 0 }
            if ($null -ne $d.vote_average) { $rating = [Math]::Round([double]$d.vote_average, 1) } else { $rating = 0 }

            $exists = $existingPaths.ContainsKey($key)
            if ($exists) {
                $totalQueueRuntime += $runtime
            }

            $queueItems.Add([PSCustomObject]@{
                RelPath = $key
                Title   = $title
                Year    = $year
                Runtime = $runtime
                Rating  = $rating
                Exists  = $exists
            })
        }

        # Sort alphabetically by Title
        $sortedQueue = @($queueItems | Sort-Object Title)

        if ($sortedQueue.Count -eq 1) { $queueWord = 'movie' } else { $queueWord = 'movies' }
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  WATCH QUEUE$($C.Rst)                              $($C.Dim)$($sortedQueue.Count) $queueWord$($C.Rst)"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
        Write-Host ''

        if ($sortedQueue.Count -eq 0) {
            Write-Host "  $($C.Dim)  Your queue is empty. Select a movie and press Q to add it.$($C.Rst)"
        } else {
            for ($i = 0; $i -lt $sortedQueue.Count; $i++) {
                $qi = $sortedQueue[$i]
                $stars = Format-StarRating $qi.Rating
                $rtStr = Format-Runtime $qi.Runtime
                if ($qi.Exists) {
                    Write-Host "  $($C.Cyn)$($i + 1).$($C.Rst) $($C.Wht)$($qi.Title)$($C.Rst) $($C.Dim)($($qi.Year))$($C.Rst)       $stars $($C.Wht)$($qi.Rating)$($C.Rst)   $($C.Dim)$rtStr$($C.Rst)"
                } else {
                    Write-Host "  $($C.Dim)$($i + 1). [MISSING] $($qi.Title) ($($qi.Year))       $stars $($qi.Rating)   $rtStr$($C.Rst)"
                }
            }
            Write-Host ''
            Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
            $totalRtStr = Format-Runtime $totalQueueRuntime
            Write-Host "  $($C.Cyn)Total Runtime: $($C.Wht)$totalRtStr$($C.Rst)  $($C.Dim)(dimmed = missing from library)$($C.Rst)"
        }

        Write-Host ''
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''

        $hasMissing = @($sortedQueue | Where-Object { -not $_.Exists }).Count -gt 0

        # Action bar
        $qActions = @()
        if ($sortedQueue.Count -gt 0) {
            $qActions += "$($C.Cyn)[#]$($C.Rst) Remove"
            $qActions += "$($C.Cyn)[I]$($C.Rst)nv. Removal"
            $qActions += "$($C.Cyn)[X]$($C.Rst) Clear All"
        }
        if ($hasMissing) {
            $qActions += "$($C.Cyn)[C]$($C.Rst) Clear Missing"
        }
        $qActions += "$($C.Cyn)[?]$($C.Rst) Help"
        $qActions += "$($C.Cyn)[0]$($C.Rst) Back to list"
        Write-Host "  $($qActions -join '  |  ')"
        Write-Host ''
        Write-Host "  $($C.Dim)Drag & drop a MIB_*.json file to import watched/queued lists.$($C.Rst)"
        Write-Host ''

        $qInput = Read-Host '  Enter choice'
        if ($null -eq $qInput) { break }
        $qTrimmed = $qInput.Trim()

        if ($qTrimmed -eq '0') { break }
        if ([string]::IsNullOrWhiteSpace($qTrimmed)) { continue }

        # --- Help ---
        if ($qTrimmed -ieq '?' -or $qTrimmed -ieq 'h' -or $qTrimmed -ieq 'help') {
            Show-HelpScreen -MenuName 'Queue'
            continue
        }

        # --- Drag & drop import ---
        $qDrop = Get-DroppedJsonPath $qTrimmed
        if ($qDrop) {
            Show-ListImportMenu -FilePath $qDrop -CacheData $CacheData -AllEntries $AllEntries
            continue
        }

        # --- Clear missing movies from queue (flag only) ---
        if ($qTrimmed -ieq 'c') {
            if ($hasMissing) {
                $missingItems = @($sortedQueue | Where-Object { -not $_.Exists })
                $confirmC = Read-Host "  Remove $($missingItems.Count) missing movie(s) from the queue? Only the queue flag is cleared - cache entries and metadata are kept. (y/n)"
                if ($null -ne $confirmC -and $confirmC.Trim() -ieq 'y') {
                    foreach ($qi in $missingItems) {
                        $CacheData[$qi.RelPath] | Add-Member -NotePropertyName 'queued' -NotePropertyValue $false -Force
                    }
                    Save-Cache -CacheData $CacheData
                    Write-Host "  $($C.Grn)Missing movies removed from watch queue.$($C.Rst)"
                    Start-Sleep -Milliseconds 1200
                }
            } else {
                Write-Host "  $($C.Red)  No missing movies in the queue.$($C.Rst)"
                Start-Sleep -Milliseconds 800
            }
            continue
        }

        # --- Clear the entire queue ---
        if ($qTrimmed -ieq 'x' -or $qTrimmed -ieq 'clear') {
            if ($sortedQueue.Count -eq 0) {
                Write-Host "  $($C.Red)  Queue is already empty.$($C.Rst)"
                Start-Sleep -Milliseconds 800
                continue
            }
            $confirmClear = Read-Host "  Remove ALL $($sortedQueue.Count) movie(s) from the queue? Only queue flags are cleared - watched flags and cache data are not affected. (y/n)"
            if ($null -ne $confirmClear -and $confirmClear.Trim() -ieq 'y') {
                foreach ($qi in $sortedQueue) {
                    $CacheData[$qi.RelPath] | Add-Member -NotePropertyName 'queued' -NotePropertyValue $false -Force
                }
                Save-Cache -CacheData $CacheData
                Write-Host "  $($C.Grn)Watch queue cleared.$($C.Rst)"
                Start-Sleep -Milliseconds 1000
            }
            continue
        }

        # --- Invert: keep only the selected numbers, remove the rest ---
        if ($qTrimmed -ieq 'i' -or $qTrimmed -ieq 'invert' -or $qTrimmed -ieq 'inv. removal') {
            if ($sortedQueue.Count -eq 0) {
                Write-Host "  $($C.Red)  Queue is empty.$($C.Rst)"
                Start-Sleep -Milliseconds 800
                continue
            }
            Write-Host "  $($C.Cyn)Enter the numbers to KEEP in the queue (space/comma separated). All others will be removed.$($C.Rst)"
            $keepStr = Read-Host '  Keep (0 to cancel)'
            if ($null -eq $keepStr -or [string]::IsNullOrWhiteSpace($keepStr)) { continue }
            $keepParts = @($keepStr -split '[,\s]+' | Where-Object { $_ -ne '' })
            if ($keepParts.Count -eq 1 -and $keepParts[0] -eq '0') { continue }
            $keepNums = @()
            $keepValid = $true
            foreach ($part in $keepParts) {
                $kn = 0
                if ([int]::TryParse($part, [ref]$kn) -and $kn -ge 1 -and $kn -le $sortedQueue.Count) {
                    $keepNums += $kn
                } else {
                    $keepValid = $false
                    break
                }
            }
            if (-not $keepValid -or $keepNums.Count -eq 0) {
                Write-Host "  $($C.Red)  Invalid selection. Enter numbers between 1 and $($sortedQueue.Count).$($C.Rst)"
                Start-Sleep -Milliseconds 900
                continue
            }
            $keepNums = @($keepNums | Select-Object -Unique)
            $removeCount = $sortedQueue.Count - $keepNums.Count
            if ($removeCount -le 0) {
                Write-Host "  $($C.Dim)  You selected every movie - nothing to remove.$($C.Rst)"
                Start-Sleep -Milliseconds 900
                continue
            }
            $confirmInv = Read-Host "  Keep $($keepNums.Count) selected movie(s) and remove the other $removeCount from the queue? Only queue flags are cleared. (y/n)"
            if ($null -ne $confirmInv -and $confirmInv.Trim() -ieq 'y') {
                for ($i = 0; $i -lt $sortedQueue.Count; $i++) {
                    if ($keepNums -notcontains ($i + 1)) {
                        $CacheData[$sortedQueue[$i].RelPath] | Add-Member -NotePropertyName 'queued' -NotePropertyValue $false -Force
                    }
                }
                Save-Cache -CacheData $CacheData
                Write-Host "  $($C.Grn)Removed $removeCount movie(s) from the queue; kept $($keepNums.Count).$($C.Rst)"
                Start-Sleep -Milliseconds 1000
            }
            continue
        }

        # --- Remove one or more movies from the queue by number ---
        $qNums = @()
        $allValid = $true
        foreach ($part in ($qTrimmed -split '[,\s]+' | Where-Object { $_ -ne '' })) {
            $qn = 0
            if ([int]::TryParse($part, [ref]$qn) -and $qn -ge 1 -and $qn -le $sortedQueue.Count) {
                $qNums += $qn
            } else {
                $allValid = $false
                break
            }
        }
        if ($allValid -and $qNums.Count -gt 0) {
            if ($sortedQueue.Count -eq 0) {
                Write-Host "  $($C.Red)  Queue is empty.$($C.Rst)"
                Start-Sleep -Milliseconds 800
                continue
            }
            $qNums = @($qNums | Select-Object -Unique)
            $confirmRem = Read-Host "  Remove $($qNums.Count) selected movie(s) from the queue? Only queue flags are cleared - cache entries are kept. (y/n)"
            if ($null -ne $confirmRem -and $confirmRem.Trim() -ieq 'y') {
                foreach ($qn in $qNums) {
                    $CacheData[$sortedQueue[$qn - 1].RelPath] | Add-Member -NotePropertyName 'queued' -NotePropertyValue $false -Force
                }
                Save-Cache -CacheData $CacheData
                Write-Host "  $($C.Grn)Removed $($qNums.Count) movie(s) from the queue.$($C.Rst)"
                Start-Sleep -Milliseconds 900
            }
            continue
        }

        Write-Host "  $($C.Red)  Unknown command: `"$qTrimmed`".$($C.Rst)"
        Start-Sleep -Milliseconds 800
    }
}

# ============================================================
# DISPLAY: Watched list
# ============================================================
function Show-WatchedView {
    param(
        [System.Collections.Generic.List[PSCustomObject]]$AllEntries,
        [hashtable]$CacheData
    )

    while ($true) {
        Clear-Host
        $existingPaths = @{}
        foreach ($entry in $AllEntries) {
            if ($entry.RelPath) { $existingPaths[$entry.RelPath] = $true }
        }

        $watchedItems = [System.Collections.Generic.List[PSCustomObject]]::new()
        $totalWatchedRuntime = 0

        foreach ($key in $CacheData.Keys) {
            $d = $CacheData[$key]
            if ($d.watched -ne $true) { continue }

            if ($d.title) { $title = $d.title } else { $title = $key }
            if ($d.release_date -and $d.release_date.Length -ge 4) { $year = $d.release_date.Substring(0, 4) } else { $year = '????' }
            if ($d.runtime) { $runtime = [int]$d.runtime } else { $runtime = 0 }
            if ($null -ne $d.vote_average) { $rating = [Math]::Round([double]$d.vote_average, 1) } else { $rating = 0 }

            $exists = $existingPaths.ContainsKey($key)
            if ($exists) {
                $totalWatchedRuntime += $runtime
            }

            $watchedItems.Add([PSCustomObject]@{
                RelPath = $key
                Title   = $title
                Year    = $year
                Runtime = $runtime
                Rating  = $rating
                Exists  = $exists
            })
        }

        # Sort alphabetically by Title
        $sortedWatched = @($watchedItems | Sort-Object Title)

        if ($sortedWatched.Count -eq 1) { $watchedWord = 'movie' } else { $watchedWord = 'movies' }
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  WATCHED LIST$($C.Rst)                             $($C.Dim)$($sortedWatched.Count) $watchedWord$($C.Rst)"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
        Write-Host ''

        if ($sortedWatched.Count -eq 0) {
            Write-Host "  $($C.Dim)  No movies marked as watched yet. Select a movie and press W to mark it.$($C.Rst)"
        } else {
            for ($i = 0; $i -lt $sortedWatched.Count; $i++) {
                $wi = $sortedWatched[$i]
                $stars = Format-StarRating $wi.Rating
                $rtStr = Format-Runtime $wi.Runtime
                if ($wi.Exists) {
                    Write-Host "  $($C.Cyn)$($i + 1).$($C.Rst) $($C.Wht)$($wi.Title)$($C.Rst) $($C.Dim)($($wi.Year))$($C.Rst)       $stars $($C.Wht)$($wi.Rating)$($C.Rst)   $($C.Dim)$rtStr$($C.Rst)"
                } else {
                    Write-Host "  $($C.Dim)$($i + 1). [MISSING] $($wi.Title) ($($wi.Year))       $stars $($wi.Rating)   $rtStr$($C.Rst)"
                }
            }
            Write-Host ''
            Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
            $totalRtStr = Format-Runtime $totalWatchedRuntime
            Write-Host "  $($C.Cyn)Total Watched Runtime: $($C.Wht)$totalRtStr$($C.Rst)  $($C.Dim)(dimmed = missing from library)$($C.Rst)"
        }

        Write-Host ''
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''

        $hasMissing = @($sortedWatched | Where-Object { -not $_.Exists }).Count -gt 0

        # Action bar
        $wActions = @()
        if ($sortedWatched.Count -gt 0) {
            $wActions += "$($C.Cyn)[#]$($C.Rst) Unwatch"
            $wActions += "$($C.Cyn)[I]$($C.Rst)nv. Removal"
            $wActions += "$($C.Cyn)[X]$($C.Rst) Clear All"
        }
        if ($hasMissing) {
            $wActions += "$($C.Cyn)[C]$($C.Rst) Clear Missing"
        }
        $wActions += "$($C.Cyn)[?]$($C.Rst) Help"
        $wActions += "$($C.Cyn)[0]$($C.Rst) Back to list"
        Write-Host "  $($wActions -join '  |  ')"
        Write-Host ''
        Write-Host "  $($C.Dim)Drag & drop a MIB_*.json file to import watched/queued lists.$($C.Rst)"
        Write-Host ''

        $wInput = Read-Host '  Enter choice'
        if ($null -eq $wInput) { break }
        $wTrimmed = $wInput.Trim()

        if ($wTrimmed -eq '0') { break }
        if ([string]::IsNullOrWhiteSpace($wTrimmed)) { continue }

        # --- Help ---
        if ($wTrimmed -ieq '?' -or $wTrimmed -ieq 'h' -or $wTrimmed -ieq 'help') {
            Show-HelpScreen -MenuName 'Watched'
            continue
        }

        # --- Drag & drop import ---
        $wDrop = Get-DroppedJsonPath $wTrimmed
        if ($wDrop) {
            Show-ListImportMenu -FilePath $wDrop -CacheData $CacheData -AllEntries $AllEntries
            continue
        }

        # --- Unwatch missing movies (flag only) ---
        if ($wTrimmed -ieq 'c') {
            if ($hasMissing) {
                $missingItems = @($sortedWatched | Where-Object { -not $_.Exists })
                $confirmC = Read-Host "  Unwatch $($missingItems.Count) missing movie(s)? Only the watched flag is cleared - cache entries and metadata are kept. (y/n)"
                if ($null -ne $confirmC -and $confirmC.Trim() -ieq 'y') {
                    foreach ($wi in $missingItems) {
                        $CacheData[$wi.RelPath] | Add-Member -NotePropertyName 'watched' -NotePropertyValue $false -Force
                    }
                    Save-Cache -CacheData $CacheData
                    Write-Host "  $($C.Grn)Missing movies removed from watched list.$($C.Rst)"
                    Start-Sleep -Milliseconds 1200
                }
            } else {
                Write-Host "  $($C.Red)  No missing movies in the watched list.$($C.Rst)"
                Start-Sleep -Milliseconds 800
            }
            continue
        }

        # --- Clear the entire watched list ---
        if ($wTrimmed -ieq 'x' -or $wTrimmed -ieq 'clear') {
            if ($sortedWatched.Count -eq 0) {
                Write-Host "  $($C.Red)  Watched list is already empty.$($C.Rst)"
                Start-Sleep -Milliseconds 800
                continue
            }
            $confirmClear = Read-Host "  Unwatch ALL $($sortedWatched.Count) movie(s)? Only watched flags are cleared - queue flags and cache data are not affected. (y/n)"
            if ($null -ne $confirmClear -and $confirmClear.Trim() -ieq 'y') {
                foreach ($wi in $sortedWatched) {
                    $CacheData[$wi.RelPath] | Add-Member -NotePropertyName 'watched' -NotePropertyValue $false -Force
                }
                Save-Cache -CacheData $CacheData
                Write-Host "  $($C.Grn)Watched list cleared.$($C.Rst)"
                Start-Sleep -Milliseconds 1000
            }
            continue
        }

        # --- Invert: keep only the selected numbers, unwatch the rest ---
        if ($wTrimmed -ieq 'i' -or $wTrimmed -ieq 'invert' -or $wTrimmed -ieq 'inv. removal') {
            if ($sortedWatched.Count -eq 0) {
                Write-Host "  $($C.Red)  Watched list is empty.$($C.Rst)"
                Start-Sleep -Milliseconds 800
                continue
            }
            Write-Host "  $($C.Cyn)Enter the numbers to KEEP as watched (space/comma separated). All others will be unwatched.$($C.Rst)"
            $keepStr = Read-Host '  Keep (0 to cancel)'
            if ($null -eq $keepStr -or [string]::IsNullOrWhiteSpace($keepStr)) { continue }
            $keepParts = @($keepStr -split '[,\s]+' | Where-Object { $_ -ne '' })
            if ($keepParts.Count -eq 1 -and $keepParts[0] -eq '0') { continue }
            $keepNums = @()
            $keepValid = $true
            foreach ($part in $keepParts) {
                $kn = 0
                if ([int]::TryParse($part, [ref]$kn) -and $kn -ge 1 -and $kn -le $sortedWatched.Count) {
                    $keepNums += $kn
                } else {
                    $keepValid = $false
                    break
                }
            }
            if (-not $keepValid -or $keepNums.Count -eq 0) {
                Write-Host "  $($C.Red)  Invalid selection. Enter numbers between 1 and $($sortedWatched.Count).$($C.Rst)"
                Start-Sleep -Milliseconds 900
                continue
            }
            $keepNums = @($keepNums | Select-Object -Unique)
            $removeCount = $sortedWatched.Count - $keepNums.Count
            if ($removeCount -le 0) {
                Write-Host "  $($C.Dim)  You selected every movie - nothing to unwatch.$($C.Rst)"
                Start-Sleep -Milliseconds 900
                continue
            }
            $confirmInv = Read-Host "  Keep $($keepNums.Count) selected movie(s) watched and unwatch the other $removeCount? Only watched flags are cleared. (y/n)"
            if ($null -ne $confirmInv -and $confirmInv.Trim() -ieq 'y') {
                for ($i = 0; $i -lt $sortedWatched.Count; $i++) {
                    if ($keepNums -notcontains ($i + 1)) {
                        $CacheData[$sortedWatched[$i].RelPath] | Add-Member -NotePropertyName 'watched' -NotePropertyValue $false -Force
                    }
                }
                Save-Cache -CacheData $CacheData
                Write-Host "  $($C.Grn)Unwatched $removeCount movie(s); kept $($keepNums.Count) watched.$($C.Rst)"
                Start-Sleep -Milliseconds 1000
            }
            continue
        }

        # --- Unwatch one or more movies by number ---
        $wNums = @()
        $allValid = $true
        foreach ($part in ($wTrimmed -split '[,\s]+' | Where-Object { $_ -ne '' })) {
            $wn = 0
            if ([int]::TryParse($part, [ref]$wn) -and $wn -ge 1 -and $wn -le $sortedWatched.Count) {
                $wNums += $wn
            } else {
                $allValid = $false
                break
            }
        }
        if ($allValid -and $wNums.Count -gt 0) {
            if ($sortedWatched.Count -eq 0) {
                Write-Host "  $($C.Red)  Watched list is empty.$($C.Rst)"
                Start-Sleep -Milliseconds 800
                continue
            }
            $wNums = @($wNums | Select-Object -Unique)
            $confirmRem = Read-Host "  Unwatch $($wNums.Count) selected movie(s)? Only watched flags are cleared - cache entries are kept. (y/n)"
            if ($null -ne $confirmRem -and $confirmRem.Trim() -ieq 'y') {
                foreach ($wn in $wNums) {
                    $CacheData[$sortedWatched[$wn - 1].RelPath] | Add-Member -NotePropertyName 'watched' -NotePropertyValue $false -Force
                }
                Save-Cache -CacheData $CacheData
                Write-Host "  $($C.Grn)Unwatched $($wNums.Count) movie(s).$($C.Rst)"
                Start-Sleep -Milliseconds 900
            }
            continue
        }

        Write-Host "  $($C.Red)  Unknown command: `"$wTrimmed`".$($C.Rst)"
        Start-Sleep -Milliseconds 800
    }
}

# ============================================================
# DISPLAY: Similar movies
# ============================================================
function Show-SimilarMovies {
    param(
        $Details,
        [System.Collections.Generic.List[PSCustomObject]]$AllEntries,
        [hashtable]$CacheData
    )

    if (-not $Details -or -not $Details.id) {
        Write-Host "  $($C.Red)No movie data available to find similar movies.$($C.Rst)"
        return
    }

    if ($Details.title) { $movieTitle = $Details.title } else { $movieTitle = 'Unknown' }
    Write-Host ''
    Write-Host "$($C.Dim)  Fetching similar movies...$($C.Rst)"

    $similar = Get-TmdbSimilarMovies -MovieId ([int]$Details.id)

    while ($true) {
        Clear-Host
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  SIMILAR TO: $($movieTitle.ToUpper())$($C.Rst)"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
        Write-Host ''

        if (-not $similar -or $similar.Count -eq 0) {
            Write-Host "  $($C.Dim)  No similar movies found on TMDB.$($C.Rst)"
            Write-Host ''
            Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
            Write-Host ''
            [void](Read-Host '  Press Enter to go back to movie details')
            return
        }

        # Build a set of cleaned library titles for matching
        $libraryTitles = [System.Collections.Generic.HashSet[string]]::new(
            [System.StringComparer]::OrdinalIgnoreCase
        )
        foreach ($entry in $AllEntries) {
            $cleaned = (Clean-MovieName $entry.RelPath).Title
            if ($cleaned) { [void]$libraryTitles.Add($cleaned) }
        }

        $showCount = [Math]::Min(10, $similar.Count)
        for ($i = 0; $i -lt $showCount; $i++) {
            $s = $similar[$i]
            if ($s.title) { $sTitle = $s.title } else { $sTitle = 'Unknown' }
            if ($s.release_date -and $s.release_date.Length -ge 4) { $sYear = $s.release_date.Substring(0, 4) } else { $sYear = '????' }
            if ($null -ne $s.vote_average) { $sRate = [Math]::Round([double]$s.vote_average, 1) } else { $sRate = 0 }
            $stars  = Format-StarRating $sRate

            # Check if in library
            $inLibrary = $libraryTitles.Contains($sTitle)
            if ($inLibrary) { $libTag = "  $($C.Grn)[IN LIBRARY]$($C.Rst)" } else { $libTag = '' }

            $num = ($i + 1).ToString().PadLeft(2)
            Write-Host "  $($C.Cyn)$num.$($C.Rst) $($C.Wht)$sTitle$($C.Rst) $($C.Dim)($sYear)$($C.Rst)  $stars $($C.Wht)$sRate$($C.Rst)$libTag"
        }

        Write-Host ''
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Cyn)[#]$($C.Rst) Select a movie to look up details  |  $($C.Cyn)[0]$($C.Rst) Back to movie details"
        Write-Host ''
        $simChoice = Read-Host '  Enter choice'
        if ($null -eq $simChoice) { return }
        $simTrimmed = $simChoice.Trim()
        if ($simTrimmed -eq '0') { return }

        $simNum = 0
        if ([int]::TryParse($simTrimmed, [ref]$simNum) -and $simNum -ge 1 -and $simNum -le $showCount) {
            $selectedSim = $similar[$simNum - 1]
            $selectedTitle = if ($selectedSim.title) { $selectedSim.title } else { 'Unknown' }

            $simDetails = $null
            $inLibEntry = $null
            foreach ($entry in $AllEntries) {
                $cleaned = (Clean-MovieName $entry.RelPath).Title
                if ($cleaned -and $cleaned -ieq $selectedTitle) {
                    $inLibEntry = $entry
                    break
                }
            }

            if ($inLibEntry -and $CacheData -and $CacheData.ContainsKey($inLibEntry.RelPath)) {
                $simDetails = $CacheData[$inLibEntry.RelPath]
            } else {
                Write-Host ''
                Write-Host "  $($C.Dim)Fetching details for '$selectedTitle'...$($C.Rst)"
                $simDetails = Get-TmdbMovieDetails -MovieId ([int]$selectedSim.id)
            }

            if ($simDetails) {
                Clear-Host
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)  SIMILAR MOVIE DETAILS$($C.Rst)  $($C.Dim)>  $selectedTitle$($C.Rst)"
                Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
                Show-MovieDetails -Details $simDetails
                Write-Host ''
                Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
                Write-Host ''
                Write-Host "  $($C.Cyn)[0]$($C.Rst) Back to similar movies list"
                Write-Host ''
                [void](Read-Host '  Press Enter to go back')
            } else {
                Write-Host "  $($C.Red)Could not retrieve details for '$selectedTitle'.$($C.Rst)"
                Start-Sleep -Milliseconds 1000
            }
        } else {
            Write-Host "  $($C.Red)Invalid selection: `"$simTrimmed`".$($C.Rst)"
            Start-Sleep -Milliseconds 800
        }
    }
}

# ============================================================
# LIST EXPORT / IMPORT (watched & queued flags, portable .json)
# ============================================================
function Export-ListFlags {
    param([hashtable]$CacheData)

    $exportType = $null
    while ($true) {
        Clear-Host
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  EXPORT WATCHED / QUEUE LIST$($C.Rst)"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Cyn)1$($C.Rst) - Export watched movies only"
        Write-Host "  $($C.Cyn)2$($C.Rst) - Export queued movies only"
        Write-Host "  $($C.Cyn)3$($C.Rst) - Export both watched and queued"
        Write-Host "  $($C.Cyn)0$($C.Rst) - Cancel"
        Write-Host ''
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''
        $choice = Read-Host '  Select what to export'
        if ($null -eq $choice) { return }
        $choiceTrimmed = $choice.Trim()
        if ($choiceTrimmed -eq '0') { return }
        switch ($choiceTrimmed) {
            '1' { $exportType = 'watched' }
            '2' { $exportType = 'queued' }
            '3' { $exportType = 'both' }
            default {
                Write-Host "  $($C.Red)Invalid option: `"$choiceTrimmed`".$($C.Rst)"
                Start-Sleep -Milliseconds 800
            }
        }
        if ($null -ne $exportType) {
            break
        }
    }

    $movies = [System.Collections.Generic.List[PSCustomObject]]::new()
    foreach ($key in @($CacheData.Keys | Sort-Object)) {
        $d = $CacheData[$key]
        $isW = ($d.watched -eq $true)
        $isQ = ($d.queued -eq $true)
        $include = $false
        switch ($exportType) {
            'watched' { if ($isW) { $include = $true } }
            'queued'  { if ($isQ) { $include = $true } }
            'both'    { if ($isW -or $isQ) { $include = $true } }
        }
        if (-not $include) { continue }

        if ($d.title) { $mTitle = $d.title } else { $mTitle = $key }
        if ($d.release_date -and $d.release_date.Length -ge 4) { $mYear = $d.release_date.Substring(0, 4) } else { $mYear = '' }

        $movies.Add([PSCustomObject][ordered]@{
            path    = $key
            title   = $mTitle
            year    = $mYear
            watched = $isW
            queued  = $isQ
        })
    }

    if ($movies.Count -eq 0) {
        Write-Host "  $($C.Dim)  Nothing to export for that selection.$($C.Rst)"
        Start-Sleep -Milliseconds 1000
        return
    }

    $stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
    switch ($exportType) {
        'watched' { $typeTag = 'Watched' }
        'queued'  { $typeTag = 'Queue' }
        'both'    { $typeTag = 'WatchedQueue' }
    }
    $fileName = "MIB_$($typeTag)_$stamp.json"
    $filePath = Join-Path $RootPrefix $fileName

    $exportObj = [PSCustomObject][ordered]@{
        format     = 'MovieInfoBrowser.ListExport'
        version    = 1
        type       = $exportType
        exported   = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        movieCount = $movies.Count
        movies     = $movies
    }

    try {
        $json = $exportObj | ConvertTo-Json -Depth 5
        $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText($filePath, $json, $utf8NoBom)
    } catch {
        Write-Host "  $($C.Red)  Failed to write export file: $_$($C.Rst)"
        [void](Read-Host '  Press Enter to continue')
        return
    }

    Write-Host ''
    Write-Host "  $($C.Grn)Exported $($movies.Count) movie(s) ($exportType) to:$($C.Rst)"
    Write-Host "  $($C.Wht)$filePath$($C.Rst)"
    Write-Host ''
    Write-Host "  $($C.Dim)Drag & drop this file onto the window at almost any prompt to import it later.$($C.Rst)"
    Write-Host ''
    [void](Read-Host '  Press Enter to continue')
}

function Show-ImportDropBox {
    # Rounded drag-and-drop box. Returns a valid file path or $null.
    $tl = [char]0x256D; $tr = [char]0x256E; $bl = [char]0x2570; $br = [char]0x256F
    $hz = [char]0x2500; $vt = [char]0x2502
    $inner = 58

    while ($true) {
        Clear-Host
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  IMPORT WATCHED / QUEUE LIST$($C.Rst)"
        Write-Host "  $($C.Prp)════════════════════════════════════════════════════════════$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Cyn)$tl$([string]::new($hz, $inner))$tr$($C.Rst)"
        Write-Host "  $($C.Cyn)$vt$($C.Rst)$('   DRAG & DROP IMPORT'.PadRight($inner))$($C.Cyn)$vt$($C.Rst)"
        Write-Host "  $($C.Cyn)$vt$($C.Rst)$(''.PadRight($inner))$($C.Cyn)$vt$($C.Rst)"
        Write-Host "  $($C.Cyn)$vt$($C.Rst)$('   Drag a MIB list export (.json) into this window,'.PadRight($inner))$($C.Cyn)$vt$($C.Rst)"
        Write-Host "  $($C.Cyn)$vt$($C.Rst)$('   or paste/type its full path below.'.PadRight($inner))$($C.Cyn)$vt$($C.Rst)"
        Write-Host "  $($C.Cyn)$vt$($C.Rst)$(''.PadRight($inner))$($C.Cyn)$vt$($C.Rst)"
        Write-Host "  $($C.Cyn)$vt$($C.Rst)$('   [Enter]  Auto-detect newest MIB_*.json in this folder'.PadRight($inner))$($C.Cyn)$vt$($C.Rst)"
        Write-Host "  $($C.Cyn)$vt$($C.Rst)$('   [0]      Cancel'.PadRight($inner))$($C.Cyn)$vt$($C.Rst)"
        Write-Host "  $($C.Cyn)$bl$([string]::new($hz, $inner))$br$($C.Rst)"
        Write-Host ''
        $p = Read-Host '  File path'
        if ($null -eq $p) { return $null }
        $pTrimmed = $p.Trim()

        if ($pTrimmed -eq '0') { return $null }

        if ([string]::IsNullOrWhiteSpace($pTrimmed)) {
            # Auto-detect newest MIB_*.json in the script folder
            $candidates = @(Get-ChildItem -LiteralPath $RootPrefix -Filter 'MIB_*.json' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
            if ($candidates.Count -eq 0) {
                Write-Host "  $($C.Red)  No MIB_*.json export files found in: $RootPrefix$($C.Rst)"
                Start-Sleep -Milliseconds 1200
                continue
            }
            return $candidates[0].FullName
        }

        $resolved = Get-DroppedJsonPath $pTrimmed
        if ($resolved) { return $resolved }

        Write-Host "  $($C.Red)  File not found or not a .json file. Try again.$($C.Rst)"
        Start-Sleep -Milliseconds 1200
    }
}

function Import-ListFlags {
    param(
        [array]$Movies,
        [hashtable]$CacheData,
        [bool]$DoWatched,
        [bool]$DoQueued
    )
    $updated = 0
    $created = 0
    foreach ($m in $Movies) {
        if (-not $m.path) { continue }
        $setW = $DoWatched -and ($m.watched -eq $true)
        $setQ = $DoQueued -and ($m.queued -eq $true)
        if (-not $setW -and -not $setQ) { continue }

        if ($CacheData.ContainsKey($m.path)) {
            if ($setW) { $CacheData[$m.path] | Add-Member -NotePropertyName 'watched' -NotePropertyValue $true -Force }
            if ($setQ) { $CacheData[$m.path] | Add-Member -NotePropertyName 'queued'  -NotePropertyValue $true -Force }
            $updated++
        } else {
            if ($m.title) { $stubTitle = $m.title } else { $stubTitle = $m.path }
            if ($m.year) { $stubYear = "$($m.year)" } else { $stubYear = '' }
            $CacheData[$m.path] = [PSCustomObject]@{
                title        = $stubTitle
                release_date = $stubYear
                watched      = [bool]$setW
                queued       = [bool]$setQ
            }
            $created++
        }
    }
    Save-Cache -CacheData $CacheData
    return @{ Updated = $updated; Created = $created }
}

function Show-ImportMovieList {
    param(
        [array]$Movies,
        [string]$Mode,   # 'watched' or 'queued'
        [hashtable]$ExistingPaths
    )
    Write-Host ''
    if ($Mode -eq 'watched') { $listTitle = 'WATCHED MOVIES IN FILE' } else { $listTitle = 'QUEUED MOVIES IN FILE' }
    Write-Host "  $($C.Cyn)$($C.Bld)  $listTitle$($C.Rst)"
    Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
    $shown = 0
    foreach ($m in ($Movies | Sort-Object title)) {
        $flagOn = ($Mode -eq 'watched' -and $m.watched -eq $true) -or ($Mode -eq 'queued' -and $m.queued -eq $true)
        if (-not $flagOn) { continue }
        $shown++
        if ($m.title) { $mTitle = $m.title } else { $mTitle = $m.path }
        if ($m.year) { $mYear = $m.year } else { $mYear = '????' }
        $inLibrary = $ExistingPaths.ContainsKey($m.path)
        if ($inLibrary) {
            Write-Host "  $($C.Dim)$shown. $mTitle ($mYear)$($C.Rst)"
        } else {
            Write-Host "  $($C.Wht)$shown. $mTitle ($mYear)$($C.Rst)  $($C.Ylw)[NEW]$($C.Rst)"
        }
    }
    if ($shown -eq 0) {
        Write-Host "  $($C.Dim)  (none)$($C.Rst)"
    }
    Write-Host ''
    Write-Host "  $($C.Dim)Greyed-out entries already exist in your library - the flag will$($C.Rst)"
    Write-Host "  $($C.Dim)be applied to their existing cache entry.$($C.Rst)"
    Write-Host "  $($C.Ylw)[NEW]$($C.Rst) $($C.Dim)entries are not in your library - a stub cache entry is created$($C.Rst)"
    Write-Host "  $($C.Dim)and shown as [MISSING] until the folder exists again.$($C.Rst)"
    Write-Host ''
    [void](Read-Host '  Press Enter to go back')
}

function Show-ListImportMenu {
    param(
        [string]$FilePath,
        [hashtable]$CacheData,
        [System.Collections.Generic.List[PSCustomObject]]$AllEntries
    )

    # --- Parse & validate ---
    $data = $null
    try {
        $raw = [System.IO.File]::ReadAllText($FilePath)
        $data = $raw | ConvertFrom-Json
    } catch {
        $data = $null
    }

    if ($null -eq $data -or $data.format -ne 'MovieInfoBrowser.ListExport' -or $null -eq $data.movies) {
        Clear-Host
        Write-Host ''
        Write-Host "  $($C.Red)$($C.Bld)  INCOMPATIBLE FILE$($C.Rst)"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Red)  This file is not a valid MovieInfoBrowser list export.$($C.Rst)"
        Write-Host "  $($C.Dim)  Expected a MIB_*.json file created via Settings -> E (Export).$($C.Rst)"
        Write-Host "  $($C.Dim)  File: $FilePath$($C.Rst)"
        Write-Host ''
        [void](Read-Host '  Press Enter to go back')
        return
    }

    $movies = @($data.movies)
    $watchedInFile = @($movies | Where-Object { $_.watched -eq $true }).Count
    $queuedInFile  = @($movies | Where-Object { $_.queued -eq $true }).Count

    $existingPaths = @{}
    foreach ($entry in $AllEntries) {
        if ($entry.RelPath) { $existingPaths[$entry.RelPath] = $true }
    }
    $inLibCount = 0
    $watchedInLibCount = 0
    $queuedInLibCount  = 0
    foreach ($m in $movies) {
        if ($m.path -and $existingPaths.ContainsKey($m.path)) {
            $inLibCount++
            if ($m.watched -eq $true) { $watchedInLibCount++ }
            if ($m.queued  -eq $true) { $queuedInLibCount++ }
        }
    }
    $notInLibCount = $movies.Count - $inLibCount

    while ($true) {
        Clear-Host
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  IMPORT LIST$($C.Rst)  $($C.Dim)>  $(Split-Path -Leaf $FilePath)$($C.Rst)"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
        Write-Host ''
        if ($data.exported) { $expStr = $data.exported } else { $expStr = 'unknown' }
        Write-Host "  $($C.Cyn)Exported:        $($C.Wht)$expStr$($C.Rst)"
        Write-Host "  $($C.Cyn)Type:            $($C.Wht)$($data.type)$($C.Rst)"
        Write-Host "  $($C.Cyn)Movies in file:  $($C.Wht)$($movies.Count)$($C.Rst)  $($C.Dim)($watchedInFile watched, $queuedInFile queued)$($C.Rst)"
        Write-Host "  $($C.Cyn)In your library: $($C.Wht)$inLibCount$($C.Rst)  $($C.Dim)|$($C.Rst)  $($C.Cyn)Not found locally: $($C.Wht)$notInLibCount$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  FULL IMPORT (CREATES MISSING STUBS)$($C.Rst)"
        Write-Host "  $($C.Prp)───────────────────────────────────────$($C.Rst)"
        if ($watchedInFile -gt 0) {
            Write-Host "  $($C.Cyn)1$($C.Rst) - Import watched flags ($watchedInFile movies)"
        } else {
            Write-Host "  $($C.Dim)1 - Import watched flags (none in file)$($C.Rst)"
        }
        if ($queuedInFile -gt 0) {
            Write-Host "  $($C.Cyn)2$($C.Rst) - Import queued flags ($queuedInFile movies)"
        } else {
            Write-Host "  $($C.Dim)2 - Import queued flags (none in file)$($C.Rst)"
        }
        if ($watchedInFile -gt 0 -and $queuedInFile -gt 0) {
            Write-Host "  $($C.Cyn)3$($C.Rst) - Import both"
        } else {
            Write-Host "  $($C.Dim)3 - Import both (requires both watched and queued)$($C.Rst)"
        }
        if ($watchedInFile -gt 0) {
            Write-Host "  $($C.Cyn)4$($C.Rst) - Print watched list from file"
        } else {
            Write-Host "  $($C.Dim)4 - Print watched list from file (none in file)$($C.Rst)"
        }
        if ($queuedInFile -gt 0) {
            Write-Host "  $($C.Cyn)5$($C.Rst) - Print queued list from file"
        } else {
            Write-Host "  $($C.Dim)5 - Print queued list from file (none in file)$($C.Rst)"
        }

        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  LIBRARY-ONLY IMPORT (SKIPS MISSING MOVIES)$($C.Rst)"
        Write-Host "  $($C.Prp)───────────────────────────────────────$($C.Rst)"
        if ($watchedInLibCount -gt 0) {
            Write-Host "  $($C.Cyn)6$($C.Rst) - Import watched flags (library only, $watchedInLibCount movies)"
        } else {
            Write-Host "  $($C.Dim)6 - Import watched flags (library only - none in file match library)$($C.Rst)"
        }
        if ($queuedInLibCount -gt 0) {
            Write-Host "  $($C.Cyn)7$($C.Rst) - Import queued flags (library only, $queuedInLibCount movies)"
        } else {
            Write-Host "  $($C.Dim)7 - Import queued flags (library only - none in file match library)$($C.Rst)"
        }
        if ($watchedInLibCount -gt 0 -and $queuedInLibCount -gt 0) {
            Write-Host "  $($C.Cyn)8$($C.Rst) - Import both (library only)"
        } else {
            Write-Host "  $($C.Dim)8 - Import both (library only - requires matching watched and queued)$($C.Rst)"
        }

        Write-Host ''
        Write-Host "  $($C.Cyn)0$($C.Rst) - Back (nothing is imported)"
        Write-Host ''
        Write-Host "  $($C.Dim)Imports are additive: they only add flags, never remove them.$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''
        $impChoice = Read-Host '  Select option'
        if ($null -eq $impChoice) { return }

        $libMovies = @($movies | Where-Object { $_.path -and $existingPaths.ContainsKey($_.path) })

        switch ($impChoice.Trim()) {
            '1' {
                if ($watchedInFile -eq 0) {
                    Write-Host "  $($C.Red)  No watched movies in this file.$($C.Rst)"
                    Start-Sleep -Milliseconds 900
                    break
                }
                $res = Import-ListFlags -Movies $movies -CacheData $CacheData -DoWatched $true -DoQueued $false
                Write-Host "  $($C.Grn)Watched import complete: $($res.Updated) existing entrie(s) updated, $($res.Created) stub entrie(s) created.$($C.Rst)"
                [void](Read-Host '  Press Enter to continue')
            }
            '2' {
                if ($queuedInFile -eq 0) {
                    Write-Host "  $($C.Red)  No queued movies in this file.$($C.Rst)"
                    Start-Sleep -Milliseconds 900
                    break
                }
                $res = Import-ListFlags -Movies $movies -CacheData $CacheData -DoWatched $false -DoQueued $true
                Write-Host "  $($C.Grn)Queue import complete: $($res.Updated) existing entrie(s) updated, $($res.Created) stub entrie(s) created.$($C.Rst)"
                [void](Read-Host '  Press Enter to continue')
            }
            '3' {
                if ($watchedInFile -eq 0 -or $queuedInFile -eq 0) {
                    Write-Host "  $($C.Red)  Option not available. File must contain both watched and queued movies.$($C.Rst)"
                    Start-Sleep -Milliseconds 900
                    break
                }
                $res = Import-ListFlags -Movies $movies -CacheData $CacheData -DoWatched $true -DoQueued $true
                Write-Host "  $($C.Grn)Import complete: $($res.Updated) existing entrie(s) updated, $($res.Created) stub entrie(s) created.$($C.Rst)"
                [void](Read-Host '  Press Enter to continue')
            }
            '4' {
                if ($watchedInFile -eq 0) {
                    Write-Host "  $($C.Red)  No watched movies in this file to print.$($C.Rst)"
                    Start-Sleep -Milliseconds 900
                    break
                }
                Show-ImportMovieList -Movies $movies -Mode 'watched' -ExistingPaths $existingPaths
            }
            '5' {
                if ($queuedInFile -eq 0) {
                    Write-Host "  $($C.Red)  No queued movies in this file to print.$($C.Rst)"
                    Start-Sleep -Milliseconds 900
                    break
                }
                Show-ImportMovieList -Movies $movies -Mode 'queued' -ExistingPaths $existingPaths
            }
            '6' {
                if ($watchedInLibCount -eq 0) {
                    Write-Host "  $($C.Red)  No watched movies in this file match your library.$($C.Rst)"
                    Start-Sleep -Milliseconds 900
                    break
                }
                $res = Import-ListFlags -Movies $libMovies -CacheData $CacheData -DoWatched $true -DoQueued $false
                Write-Host "  $($C.Grn)Library-only watched import complete: $($res.Updated) existing entrie(s) updated.$($C.Rst)"
                [void](Read-Host '  Press Enter to continue')
            }
            '7' {
                if ($queuedInLibCount -eq 0) {
                    Write-Host "  $($C.Red)  No queued movies in this file match your library.$($C.Rst)"
                    Start-Sleep -Milliseconds 900
                    break
                }
                $res = Import-ListFlags -Movies $libMovies -CacheData $CacheData -DoWatched $false -DoQueued $true
                Write-Host "  $($C.Grn)Library-only queue import complete: $($res.Updated) existing entrie(s) updated.$($C.Rst)"
                [void](Read-Host '  Press Enter to continue')
            }
            '8' {
                if ($watchedInLibCount -eq 0 -or $queuedInLibCount -eq 0) {
                    Write-Host "  $($C.Red)  Option not available. File must contain matching watched and queued movies in your library.$($C.Rst)"
                    Start-Sleep -Milliseconds 900
                    break
                }
                $res = Import-ListFlags -Movies $libMovies -CacheData $CacheData -DoWatched $true -DoQueued $true
                Write-Host "  $($C.Grn)Library-only import complete: $($res.Updated) existing entrie(s) updated.$($C.Rst)"
                [void](Read-Host '  Press Enter to continue')
            }
            '0' { return }
            default {
                Write-Host "  $($C.Red)Invalid option: `"$impChoice`".$($C.Rst)"
                Start-Sleep -Milliseconds 800
            }
        }
    }
}

# ============================================================
# FILTER ENGINE
# ============================================================
function Get-FilteredEntries {
    param(
        [System.Collections.Generic.List[PSCustomObject]]$AllEntries,
        [string]$FilterType,
        [string]$FilterValue,
        [hashtable]$CacheData
    )

    $result = [System.Collections.Generic.List[PSCustomObject]]::new()

    foreach ($entry in $AllEntries) {
        $rel = $entry.RelPath

        switch ($FilterType) {
            'top-level' {
                if (-not $entry.IsRecursed) { $result.Add($entry) }
            }
            'nested' {
                if ($entry.IsRecursed) { $result.Add($entry) }
            }
            'nested-container' {
                if ($entry.IsRecursed -and $rel.StartsWith($FilterValue + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
                    $result.Add($entry)
                }
            }
            'name' {
                if ($rel.IndexOf($FilterValue, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    $result.Add($entry)
                }
            }
            'genre' {
                if ($CacheData.ContainsKey($rel)) {
                    $d = $CacheData[$rel]
                    if ($d.genres) {
                        foreach ($g in $d.genres) {
                            if ($g.name -and $g.name -ieq $FilterValue) {
                                $result.Add($entry)
                                break
                            }
                        }
                    }
                }
            }
            'cached' {
                if ($CacheData.ContainsKey($rel)) { $result.Add($entry) }
            }
            'uncached' {
                if (-not $CacheData.ContainsKey($rel)) { $result.Add($entry) }
            }
            'watched' {
                if ($CacheData.ContainsKey($rel) -and $CacheData[$rel].watched -eq $true) {
                    $result.Add($entry)
                }
            }
            'unwatched' {
                if (-not $CacheData.ContainsKey($rel) -or $CacheData[$rel].watched -ne $true) {
                    $result.Add($entry)
                }
            }
            default {
                $result.Add($entry)
            }
        }
    }

    return $result
}

# ============================================================
# SORT ENGINE
# ============================================================
function Get-SortedEntries {
    param(
        [System.Collections.Generic.List[PSCustomObject]]$EntriesToSort,
        [string]$SortType,
        [hashtable]$CacheData
    )

    switch ($SortType) {
        'name-asc'  { return [System.Collections.Generic.List[PSCustomObject]]($EntriesToSort | Sort-Object RelPath) }
        'name-desc' { return [System.Collections.Generic.List[PSCustomObject]]($EntriesToSort | Sort-Object RelPath -Descending) }
        'year-desc' {
            return [System.Collections.Generic.List[PSCustomObject]]($EntriesToSort | Sort-Object {
                if ($CacheData.ContainsKey($_.RelPath) -and $CacheData[$_.RelPath].release_date -and $CacheData[$_.RelPath].release_date.Length -ge 4) {
                    $yr = 0; if ([int]::TryParse($CacheData[$_.RelPath].release_date.Substring(0, 4), [ref]$yr)) { $yr } else { 0 }
                } else { 0 }
            } -Descending)
        }
        'year-asc' {
            return [System.Collections.Generic.List[PSCustomObject]]($EntriesToSort | Sort-Object {
                if ($CacheData.ContainsKey($_.RelPath) -and $CacheData[$_.RelPath].release_date -and $CacheData[$_.RelPath].release_date.Length -ge 4) {
                    $yr = 0; if ([int]::TryParse($CacheData[$_.RelPath].release_date.Substring(0, 4), [ref]$yr)) { $yr } else { 9999 }
                } else { 9999 }
            })
        }
        'rating-desc' {
            return [System.Collections.Generic.List[PSCustomObject]]($EntriesToSort | Sort-Object {
                if ($CacheData.ContainsKey($_.RelPath) -and $null -ne $CacheData[$_.RelPath].vote_average) {
                    [double]$CacheData[$_.RelPath].vote_average
                } else { -1 }
            } -Descending)
        }
        'rating-asc' {
            return [System.Collections.Generic.List[PSCustomObject]]($EntriesToSort | Sort-Object {
                if ($CacheData.ContainsKey($_.RelPath) -and $null -ne $CacheData[$_.RelPath].vote_average) {
                    [double]$CacheData[$_.RelPath].vote_average
                } else { 999 }
            })
        }
        'runtime-desc' {
            return [System.Collections.Generic.List[PSCustomObject]]($EntriesToSort | Sort-Object {
                if ($CacheData.ContainsKey($_.RelPath) -and $CacheData[$_.RelPath].runtime) {
                    [int]$CacheData[$_.RelPath].runtime
                } else { -1 }
            } -Descending)
        }
        'runtime-asc' {
            return [System.Collections.Generic.List[PSCustomObject]]($EntriesToSort | Sort-Object {
                if ($CacheData.ContainsKey($_.RelPath) -and $CacheData[$_.RelPath].runtime) {
                    [int]$CacheData[$_.RelPath].runtime
                } else { 99999 }
            })
        }
        default { return $EntriesToSort }
    }
}

# ============================================================
# FILTER MENU
# ============================================================
function Show-FilterMenu {
    param(
        [System.Collections.Generic.List[PSCustomObject]]$AllEntries,
        [hashtable]$CacheData
    )

    while ($true) {
        Clear-Host
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  FILTER OPTIONS$($C.Rst)"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Cyn)1$($C.Rst) - Show only top-level folders"
        Write-Host "  $($C.Cyn)2$($C.Rst) - Show only nested/recursed folders"

        # Show container breakdown
        $containers = @{}
        foreach ($entry in $AllEntries) {
            if ($entry.IsRecursed) {
                $parts = $entry.RelPath.Split('\')
                $containerName = $parts[0]
                if (-not $containers.ContainsKey($containerName)) { $containers[$containerName] = 0 }
                $containers[$containerName]++
            }
        }
        if ($containers.Count -gt 0) {
            $sortedContainers = $containers.GetEnumerator() | Sort-Object Key
            $cIdx = 0
            foreach ($c in $sortedContainers) {
                $cIdx++
                if ($cIdx -lt $containers.Count) { $prefix = '|--' } else { $prefix = '`--' }
                Write-Host "      $($C.Dim)$prefix $($c.Key) ($($c.Value) entries)$($C.Rst)"
            }
            Write-Host "      $($C.Dim)  -> Enter 2, then pick a container to drill in$($C.Rst)"
        }

        Write-Host "  $($C.Cyn)3$($C.Rst) - Filter by name (search)"
        Write-Host "  $($C.Cyn)4$($C.Rst) - Filter by genre (requires cached data)"

        # Show genre preview
        $genreMap = @{}
        foreach ($entry in $AllEntries) {
            if ($CacheData.ContainsKey($entry.RelPath) -and $CacheData[$entry.RelPath].genres) {
                foreach ($g in $CacheData[$entry.RelPath].genres) {
                    if ($g.name) {
                        if (-not $genreMap.ContainsKey($g.name)) { $genreMap[$g.name] = 0 }
                        $genreMap[$g.name]++
                    }
                }
            }
        }

        Write-Host "  $($C.Cyn)5$($C.Rst) - Show only cached movies"
        Write-Host "  $($C.Cyn)6$($C.Rst) - Show only uncached movies"
        Write-Host "  $($C.Cyn)7$($C.Rst) - Show only watched movies"
        Write-Host "  $($C.Cyn)8$($C.Rst) - Show only unwatched movies"
        Write-Host "  $($C.Cyn)0$($C.Rst) - Clear all filters (show all)"
        Write-Host ''
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''

        $choice = Read-Host '  Select filter'
        if ($null -eq $choice) { return @{ Type = 'none'; Value = ''; Label = '' } }
        $choiceTrimmed = $choice.Trim()

        switch ($choiceTrimmed) {
            '0' { return @{ Type = 'none'; Value = ''; Label = '' } }
            '1' { return @{ Type = 'top-level'; Value = ''; Label = 'Top-level only' } }
            '2' {
                if ($containers.Count -gt 0) {
                    while ($true) {
                        Clear-Host
                        Write-Host ''
                        Write-Host "  $($C.Cyn)Select a container to browse (or Enter for all nested, 0 to cancel):$($C.Rst)"
                        $cList = @($containers.GetEnumerator() | Sort-Object Key)
                        for ($ci = 0; $ci -lt $cList.Count; $ci++) {
                            Write-Host "    $($C.Cyn)$($ci + 1)$($C.Rst) - $($cList[$ci].Key) ($($cList[$ci].Value) entries)"
                        }
                        Write-Host "    $($C.Dim)Enter - All nested folders$($C.Rst)"
                        Write-Host ''
                        $cPick = Read-Host '    Select'
                        $cPickTrimmed = $cPick.Trim()
                        if ([string]::IsNullOrWhiteSpace($cPickTrimmed)) {
                            return @{ Type = 'nested'; Value = ''; Label = 'Nested only' }
                        }
                        if ($cPickTrimmed -eq '0') {
                            break
                        }
                        $cNum = 0
                        if ([int]::TryParse($cPickTrimmed, [ref]$cNum) -and $cNum -ge 1 -and $cNum -le $cList.Count) {
                            $containerName = $cList[$cNum - 1].Key
                            return @{ Type = 'nested-container'; Value = $containerName; Label = "Nested > $containerName" }
                        }
                        Write-Host "    Invalid container number: `"$cPickTrimmed`"" -ForegroundColor Red
                        Start-Sleep -Milliseconds 800
                    }
                    continue
                }
                return @{ Type = 'nested'; Value = ''; Label = 'Nested only' }
            }
            '3' {
                Write-Host ''
                $searchTerm = Read-Host '  Enter search term'
                if ([string]::IsNullOrWhiteSpace($searchTerm)) {
                    Write-Host "  Search term cannot be empty." -ForegroundColor Red
                    Start-Sleep -Milliseconds 800
                    continue
                }
                return @{ Type = 'name'; Value = $searchTerm.Trim(); Label = "Search: `"$($searchTerm.Trim())`"" }
            }
            '4' {
                if ($genreMap.Count -eq 0) {
                    Write-Host "    No genres available. Cache some movies first." -ForegroundColor Red
                    Start-Sleep -Milliseconds 1500
                    continue
                }
                while ($true) {
                    Clear-Host
                    Write-Host ''
                    Write-Host "  $($C.Cyn)Available genres (0 to cancel):$($C.Rst)"
                    $gList = @($genreMap.GetEnumerator() | Sort-Object Value -Descending)
                    for ($gi = 0; $gi -lt $gList.Count; $gi++) {
                        Write-Host "    $($C.Cyn)$($gi + 1)$($C.Rst) - $($gList[$gi].Key) $($C.Dim)($($gList[$gi].Value))$($C.Rst)"
                    }
                    Write-Host ''
                    $gPick = Read-Host '    Select genre'
                    $gPickTrimmed = $gPick.Trim()
                    if ($gPickTrimmed -eq '0') {
                        break
                    }
                    $gNum = 0
                    if ([int]::TryParse($gPickTrimmed, [ref]$gNum) -and $gNum -ge 1 -and $gNum -le $gList.Count) {
                        $genreName = $gList[$gNum - 1].Key
                        return @{ Type = 'genre'; Value = $genreName; Label = "Genre: $genreName" }
                    }
                    Write-Host "    Invalid genre number: `"$gPick`"" -ForegroundColor Red
                    Start-Sleep -Milliseconds 800
                }
                continue
            }
            '5' { return @{ Type = 'cached';    Value = ''; Label = 'Cached only' } }
            '6' { return @{ Type = 'uncached';  Value = ''; Label = 'Uncached only' } }
            '7' { return @{ Type = 'watched';   Value = ''; Label = 'Watched only' } }
            '8' { return @{ Type = 'unwatched'; Value = ''; Label = 'Unwatched only' } }
            default {
                Write-Host "  Invalid option: `"$choiceTrimmed`"" -ForegroundColor Red
                Start-Sleep -Milliseconds 800
            }
        }
    }
}

# ============================================================
# SORT MENU
# ============================================================
function Show-SortMenu {
    while ($true) {
        Clear-Host
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  SORT OPTIONS$($C.Rst)"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Cyn)1$($C.Rst) - By name A-Z $($C.Dim)(default)$($C.Rst)"
        Write-Host "  $($C.Cyn)2$($C.Rst) - By name Z-A"
        Write-Host "  $($C.Cyn)3$($C.Rst) - By year (newest first) $($C.Dim)*$($C.Rst)"
        Write-Host "  $($C.Cyn)4$($C.Rst) - By year (oldest first) $($C.Dim)*$($C.Rst)"
        Write-Host "  $($C.Cyn)5$($C.Rst) - By rating (highest first) $($C.Dim)*$($C.Rst)"
        Write-Host "  $($C.Cyn)6$($C.Rst) - By rating (lowest first) $($C.Dim)*$($C.Rst)"
        Write-Host "  $($C.Cyn)7$($C.Rst) - By runtime (longest first) $($C.Dim)*$($C.Rst)"
        Write-Host "  $($C.Cyn)8$($C.Rst) - By runtime (shortest first) $($C.Dim)*$($C.Rst)"
        Write-Host "  $($C.Cyn)0$($C.Rst) - Cancel"
        Write-Host ''
        Write-Host "  $($C.Dim)* Requires cached data - uncached movies sorted to end$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''

        $choice = Read-Host '  Select sort order'
        if ($null -eq $choice) { return $null }
        $choiceTrimmed = $choice.Trim()
        switch ($choiceTrimmed) {
            '0' { return $null }
            '1' { return @{ Type = 'name-asc';     Label = 'Name A-Z' } }
            '2' { return @{ Type = 'name-desc';    Label = 'Name Z-A' } }
            '3' { return @{ Type = 'year-desc';    Label = 'Year (newest)' } }
            '4' { return @{ Type = 'year-asc';     Label = 'Year (oldest)' } }
            '5' { return @{ Type = 'rating-desc';  Label = 'Rating (highest)' } }
            '6' { return @{ Type = 'rating-asc';   Label = 'Rating (lowest)' } }
            '7' { return @{ Type = 'runtime-desc'; Label = 'Runtime (longest)' } }
            '8' { return @{ Type = 'runtime-asc';  Label = 'Runtime (shortest)' } }
            default {
                Write-Host "  $($C.Red)Invalid option: `"$choiceTrimmed`".$($C.Rst)"
                Start-Sleep -Milliseconds 800
            }
        }
    }
}

# ============================================================
# SETTINGS MENU
# ============================================================
function Show-SettingsMenu {
    param([hashtable]$CacheData, [System.Collections.Generic.List[PSCustomObject]]$AllEntries)

    $settingsWarning = $null
    while ($true) {
        # Find orphaned cache entries
        $currentPaths = @{}
        foreach ($e in $AllEntries) {
            if ($e.RelPath) { $currentPaths[$e.RelPath] = $true }
        }
        $orphanedKeys = @()
        foreach ($key in $CacheData.Keys) {
            if (-not $currentPaths.ContainsKey($key)) { $orphanedKeys += $key }
        }
        $orphanedCount = $orphanedKeys.Count
        $cachedMoviesCount = $CacheData.Count

        Clear-Host
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  SETTINGS$($C.Rst)"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
        if ($settingsWarning) {
            Write-Host "  $($C.Red)$($C.Bld)WARNING: $settingsWarning$($C.Rst)"
            Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        }
        Write-Host ''
        Write-Host "  $($C.Cyn)1$($C.Rst) - Clear ALL cache $($C.Dim)($($cachedMoviesCount) entries - watched/queued are kept)$($C.Rst)"
        Write-Host "  $($C.Cyn)2$($C.Rst) - Clear cache for specific movie(s) $($C.Dim)(supports invert)$($C.Rst)"
        
        if ($orphanedCount -gt 0) {
            Write-Host "  $($C.Cyn)3$($C.Rst) - Delete cache entries for missing movies $($C.Dim)($($orphanedCount) entries)$($C.Rst)"
        } else {
            Write-Host "  $($C.Dim)3 - Delete cache entries for missing movies (0)$($C.Rst)"
        }
        
        Write-Host "  $($C.Cyn)4 / E$($C.Rst) - Export watched/queued list to .json $($C.Dim)(MIB_*.json, timestamped)$($C.Rst)"
        Write-Host "  $($C.Cyn)5$($C.Rst) - View cached movies list"
        if ($cachedMoviesCount -gt 0) {
            Write-Host "  $($C.Cyn)6$($C.Rst) - Re-match a cached movie (choose different TMDB result)"
        } else {
            Write-Host "  $($C.Dim)6 - Re-match a cached movie (cache is empty)$($C.Rst)"
        }

        # Configuration Settings
        Write-Host ''
        Write-Host "  $($C.Cyn)$($C.Bld)  AESTHETICS & PERFORMANCE SETTINGS$($C.Rst)"
        Write-Host "  $($C.Prp)───────────────────────────────────────$($C.Rst)"
        Write-Host "  $($C.Cyn)7$($C.Rst) - Change list render delay $($C.Dim)(Current: $($script:RenderDelayMs) ms) $($C.Wht)[default: 1]$($C.Rst)"
        Write-Host "  $($C.Cyn)8$($C.Rst) - Change page size $($C.Dim)(Current: $($script:PageSize) movies) $($C.Wht)[default: 45]$($C.Rst)"
        Write-Host "  $($C.Cyn)9$($C.Rst) - Change TMDB API query batch delay $($C.Dim)(Current: $($script:BatchDelayMs) ms) $($C.Wht)[default: 25]$($C.Rst)"
        Write-Host "  $($C.Cyn)10$($C.Rst) - Change scanning thread count $($C.Dim)(Current: $($script:ThreadCount)) $($C.Wht)[default: 4]$($C.Rst)"
        Write-Host "  $($C.Cyn)I$($C.Rst) - Import watched/queued list from .json $($C.Dim)(drag & drop supported)$($C.Rst)"

        Write-Host ''
        Write-Host "  $($C.Cyn)0$($C.Rst) - Back  |  $($C.Cyn)[?]$($C.Rst) Help"
        Write-Host ''
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''

        $choice = Read-Host '  Select option'
        if ($null -eq $choice) { return 'none' }
        $choiceTrimmed = $choice.Trim()

        # --- Help ---
        if ($choiceTrimmed -ieq '?' -or $choiceTrimmed -ieq 'h' -or $choiceTrimmed -ieq 'help') {
            Show-HelpScreen -MenuName 'Settings'
            continue
        }

        # --- Drag & drop import ---
        $setDrop = Get-DroppedJsonPath $choiceTrimmed
        if ($setDrop) {
            Show-ListImportMenu -FilePath $setDrop -CacheData $CacheData -AllEntries $AllEntries
            continue
        }

        switch ($choiceTrimmed) {
            '1' {
                if ($cachedMoviesCount -eq 0) {
                    Write-Host "  $($C.Dim)  Cache is already empty.$($C.Rst)"
                    Start-Sleep -Milliseconds 1000
                    return 'none'
                }
                Write-Host ''
                $confirm = Read-Host "  Delete cached data for $($cachedMoviesCount) movie(s)? Watched/queued movies will be kept. (y/n)"
                if ($confirm.Trim() -ieq 'y') {
                    return 'clear-all'
                }
                break
            }
            '2' {
                if ($cachedMoviesCount -eq 0) {
                    Write-Host "  $($C.Dim)  Cache is empty. Nothing to clear.$($C.Rst)"
                    Start-Sleep -Milliseconds 1000
                    break
                }
                # List cached movies
                Write-Host ''
                Write-Host "  $($C.Cyn)Cached movies:$($C.Rst)"
                $cachedKeys = @($CacheData.Keys | Sort-Object)
                for ($ci = 0; $ci -lt $cachedKeys.Count; $ci++) {
                    $k = $cachedKeys[$ci]
                    if ($CacheData[$k].title) { $title = " - $($CacheData[$k].title)" } else { $title = '' }
                    $indicators = ''
                    if ($CacheData[$k].watched -eq $true) { $indicators += " $($C.Grn)[W]$($C.Rst)" }
                    if ($CacheData[$k].queued  -eq $true) { $indicators += " $($C.Ylw)[Q]$($C.Rst)" }
                    if ($k.Contains('\')) {
                        $colored = Format-ColorizedPath $k
                        Write-Host "    $($C.Cyn)$($ci + 1)$($C.Rst) - $colored$($C.Dim)$title$($C.Rst)$indicators"
                    } else {
                        Write-Host "    $($C.Cyn)$($ci + 1)$($C.Rst) - $($C.Grn)$k$($C.Rst)$($C.Dim)$title$($C.Rst)$indicators"
                    }
                }
                Write-Host ''
                Write-Host "  $($C.Dim)Enter numbers to CLEAR separated by commas or spaces (e.g., 1, 3, 5 or 1 3 5)$($C.Rst)"
                Write-Host "  $($C.Dim)Prefix with I to INVERT (e.g., I 1 3 5 clears everything EXCEPT 1, 3 and 5)$($C.Rst)"
                $pickStr = Read-Host '  Select movies to clear'
                if ($null -eq $pickStr) { break }
                $pickTrimmed = $pickStr.Trim()
                if ([string]::IsNullOrWhiteSpace($pickTrimmed)) { break }

                $invert = $false
                if ($pickTrimmed -imatch '^(i|invert)\s+(.+)$') {
                    $invert = $true
                    $pickTrimmed = $Matches[2].Trim()
                }

                $pickNums = @()
                $picksValid = $true
                foreach ($p in ($pickTrimmed -split '[,\s]+' | Where-Object { $_ -ne '' })) {
                    $pNum = 0
                    if ([int]::TryParse($p, [ref]$pNum) -and $pNum -ge 1 -and $pNum -le $cachedKeys.Count) {
                        $pickNums += $pNum
                    } else {
                        $picksValid = $false
                        break
                    }
                }
                if (-not $picksValid -or $pickNums.Count -eq 0) {
                    Write-Host "  $($C.Red)  Invalid selection. Enter numbers between 1 and $($cachedKeys.Count).$($C.Rst)"
                    Start-Sleep -Milliseconds 1000
                    continue
                }
                $pickNums = @($pickNums | Select-Object -Unique)

                if ($invert) {
                    $toRemove = @()
                    for ($ci = 0; $ci -lt $cachedKeys.Count; $ci++) {
                        if ($pickNums -notcontains ($ci + 1)) { $toRemove += $cachedKeys[$ci] }
                    }
                    if ($toRemove.Count -eq 0) {
                        Write-Host "  $($C.Dim)  You selected every movie - nothing to clear.$($C.Rst)"
                        Start-Sleep -Milliseconds 1000
                        continue
                    }
                    $confirm = Read-Host "  KEEP the $($pickNums.Count) selected movie(s) and DELETE cache for the other $($toRemove.Count)? This removes their cache entries including watched/queued flags. (y/n)"
                } else {
                    $toRemove = @()
                    foreach ($pn in $pickNums) { $toRemove += $cachedKeys[$pn - 1] }
                    $confirm = Read-Host "  Delete cache for the $($toRemove.Count) selected movie(s)? This removes their cache entries including watched/queued flags. (y/n)"
                }
                if ($confirm.Trim() -ieq 'y') {
                    return "clear-specific:$($toRemove -join '|')"
                }
                break
            }
            '3' {
                if ($orphanedCount -eq 0) {
                    Write-Host "$($C.Red)  Option not available. No orphaned cache entries found.$($C.Rst)"
                    Start-Sleep -Milliseconds 1000
                    break
                }
                Write-Host ''
                Write-Host "  $($C.Org)  This PERMANENTLY deletes the entire cache entry for each missing movie,$($C.Rst)"
                Write-Host "  $($C.Org)  including any watched/queued flags and TMDB metadata.$($C.Rst)"
                Write-Host "  $($C.Dim)  To only clear flags on missing movies instead, use C in the Queue or Watched views.$($C.Rst)"
                Write-Host ''
                Write-Host "  $($C.Cyn)  Missing cached entries ($orphanedCount):$($C.Rst)"
                foreach ($oKey in ($orphanedKeys | Sort-Object)) {
                    $oEntry = $CacheData[$oKey]
                    if ($oEntry -and $oEntry.title) { $oTitle = $oEntry.title } else { $oTitle = $oKey }
                    if ($oEntry -and $oEntry.release_date -and $oEntry.release_date.Length -ge 4) { $oYear = $oEntry.release_date.Substring(0, 4) } else { $oYear = '????' }
                    Write-Host "    $($C.Wht)$oTitle$($C.Rst) $($C.Dim)($oYear)$($C.Rst)"
                    if ($oEntry -and $oEntry.overview) {
                        $oSyn = ($oEntry.overview -replace "`r?`n", ' ').Trim()
                        if ($oSyn.Length -gt 90) { $oSyn = $oSyn.Substring(0, 90) + '...' }
                        Write-Host "    $($C.Dim)L-- $oSyn$($C.Rst)"
                    }
                }
                Write-Host ''
                while ($true) {
                    $confirm = Read-Host "  Delete entire cache entries for $($orphanedCount) movie(s) no longer in library? (y/n)"
                    if ($null -eq $confirm) { $confirmTrimmed = '' } else { $confirmTrimmed = $confirm.Trim().ToLower() }
                    if ($confirmTrimmed -eq 'y' -or $confirmTrimmed -eq 'yes') { return "clear-specific:$($orphanedKeys -join '|')" }
                    if ($confirmTrimmed -eq 'n' -or $confirmTrimmed -eq 'no' -or $confirmTrimmed -eq '0') { break }
                    Write-Host "  $($C.Red)  Please enter y, n, or 0 to cancel.$($C.Rst)"
                }
                break
            }
            '4' {
                Export-ListFlags -CacheData $CacheData
                break
            }
            'e' {
                Export-ListFlags -CacheData $CacheData
                break
            }
            '5' {
                Clear-Host
                Write-Host ''
                if ($cachedMoviesCount -eq 0) {
                    Write-Host "  $($C.Dim)  Cache is empty.$($C.Rst)"
                } else {
                    Write-Host "  $($C.Cyn)$($C.Bld)  CACHED MOVIES$($C.Rst)  $($C.Dim)($($cachedMoviesCount) entries)$($C.Rst)"
                    Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
                    Write-Host ''
                    $sortedKeys = $CacheData.Keys | Sort-Object
                    $idx = 0
                    foreach ($key in $sortedKeys) {
                        $idx++
                        if ($CacheData[$key].title) { $title = " - $($CacheData[$key].title)" } else { $title = '' }
                        $indicators = ''
                        if ($CacheData[$key].watched -eq $true) { $indicators += " $($C.Grn)[W]$($C.Rst)" }
                        if ($CacheData[$key].queued  -eq $true) { $indicators += " $($C.Ylw)[Q]$($C.Rst)" }
                        if ($key.Contains('\')) {
                            $colored = Format-ColorizedPath $key
                            Write-Host "  $($C.Dim)$idx.$($C.Rst) $colored$($C.Dim)$title$($C.Rst)$indicators"
                        } else {
                            Write-Host "  $($C.Dim)$idx.$($C.Rst) $($C.Grn)$key$($C.Rst)$($C.Dim)$title$($C.Rst)$indicators"
                        }
                    }
                }
                Write-Host ''
                Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
                Write-Host ''
                [void](Read-Host '  Press Enter to go back')
            }
            '6' {
                if ($cachedMoviesCount -eq 0) {
                    Write-Host "  $($C.Dim)  Cache is empty. Nothing to re-match.$($C.Rst)"
                    Start-Sleep -Milliseconds 1000
                    break
                }
                Clear-Host
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)  RE-MATCH MOVIE$($C.Rst)  $($C.Dim)Choose a movie to re-match$($C.Rst)"
                Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
                Write-Host ''
                $rmKeys = @($CacheData.Keys | Sort-Object)
                for ($ri = 0; $ri -lt $rmKeys.Count; $ri++) {
                    $k = $rmKeys[$ri]
                    if ($CacheData[$k].title) { $title = " - $($CacheData[$k].title)" } else { $title = '' }
                    if ($k.Contains('\')) {
                        $colored = Format-ColorizedPath $k
                        Write-Host "  $($C.Cyn)$($ri + 1)$($C.Rst) - $colored$($C.Dim)$title$($C.Rst)"
                    } else {
                        Write-Host "  $($C.Cyn)$($ri + 1)$($C.Rst) - $($C.Grn)$k$($C.Rst)$($C.Dim)$title$($C.Rst)"
                    }
                }
                Write-Host ''
                Write-Host "  $($C.Cyn)0$($C.Rst) - Cancel"
                Write-Host ''
                Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
                Write-Host ''
                $rmPick = Read-Host '  Select movie to re-match'
                if ($null -eq $rmPick) { break }
                $rmPickTrimmed = $rmPick.Trim()
                if ($rmPickTrimmed -eq '0' -or [string]::IsNullOrWhiteSpace($rmPickTrimmed)) {
                    break
                }
                $rmNum = 0
                if ([int]::TryParse($rmPickTrimmed, [ref]$rmNum) -and $rmNum -ge 1 -and $rmNum -le $rmKeys.Count) {
                    $relPath = $rmKeys[$rmNum - 1]
                    return "rematch:$relPath"
                }
                Write-Host "  $($C.Red)Invalid selection: `"$rmPickTrimmed`".$($C.Rst)"
                Start-Sleep -Milliseconds 1000
                break
            }
            'i' {
                $importPath = Show-ImportDropBox
                if ($importPath) {
                    Show-ListImportMenu -FilePath $importPath -CacheData $CacheData -AllEntries $AllEntries
                }
                break
            }
            '7' {
                Write-Host ''
                $val = Read-Host "  Enter render delay in ms [default: 1]"
                if ($null -eq $val) { break }
                $num = 0
                if ([int]::TryParse($val.Trim(), [ref]$num) -and $num -ge 0) {
                    try {
                        Set-ScriptVariable -VarName 'RenderDelayMs' -Value $num
                        $script:RenderDelayMs = $num
                        $settingsWarning = $null
                        Write-Host "  $($C.Grn)Render delay updated to $num ms.$($C.Rst)"
                        Start-Sleep -Milliseconds 1000
                    } catch {
                        $settingsWarning = "Failed to save settings: $($_.Exception.Message)"
                        Write-Host "  $($C.Red)Error: $settingsWarning$($C.Rst)"
                        Start-Sleep -Seconds 2
                    }
                } else {
                    Write-Host "  $($C.Red)Invalid render delay. Please enter a non-negative integer.$($C.Rst)"
                    Start-Sleep -Milliseconds 1200
                }
                break
            }
            '8' {
                Write-Host ''
                $val = Read-Host "  Enter page size (movies per page) [default: 45]"
                if ($null -eq $val) { break }
                $num = 0
                if ([int]::TryParse($val.Trim(), [ref]$num) -and $num -ge 1) {
                    try {
                        Set-ScriptVariable -VarName 'PageSize' -Value $num
                        $script:PageSize = $num
                        $settingsWarning = $null
                        Write-Host "  $($C.Grn)Page size updated to $num movies.$($C.Rst)"
                        Start-Sleep -Milliseconds 1000
                    } catch {
                        $settingsWarning = "Failed to save settings: $($_.Exception.Message)"
                        Write-Host "  $($C.Red)Error: $settingsWarning$($C.Rst)"
                        Start-Sleep -Seconds 2
                    }
                } else {
                    Write-Host "  $($C.Red)Invalid page size. Please enter an integer greater than or equal to 1.$($C.Rst)"
                    Start-Sleep -Milliseconds 1200
                }
                break
            }
            '9' {
                Write-Host ''
                $val = Read-Host "  Enter TMDB query batch delay in ms [default: 25]"
                if ($null -eq $val) { break }
                $num = 0
                if ([int]::TryParse($val.Trim(), [ref]$num) -and $num -ge 0) {
                    try {
                        Set-ScriptVariable -VarName 'BatchDelayMs' -Value $num
                        $script:BatchDelayMs = $num
                        $settingsWarning = $null
                        Write-Host "  $($C.Grn)TMDB batch delay updated to $num ms.$($C.Rst)"
                        Start-Sleep -Milliseconds 1000
                    } catch {
                        $settingsWarning = "Failed to save settings: $($_.Exception.Message)"
                        Write-Host "  $($C.Red)Error: $settingsWarning$($C.Rst)"
                        Start-Sleep -Seconds 2
                    }
                } else {
                    Write-Host "  $($C.Red)Invalid batch delay. Please enter a non-negative integer.$($C.Rst)"
                    Start-Sleep -Milliseconds 1200
                }
                break
            }
            '10' {
                Write-Host ''
                $val = Read-Host "  Enter thread count (concurrency) [default: 4]"
                if ($null -eq $val) { break }
                $num = 0
                if ([int]::TryParse($val.Trim(), [ref]$num) -and $num -ge 1) {
                    try {
                        Set-ScriptVariable -VarName 'ThreadCount' -Value $num
                        $script:ThreadCount = $num
                        $settingsWarning = $null
                        Write-Host "  $($C.Grn)Thread count updated to $num.$($C.Rst)"
                        Start-Sleep -Milliseconds 1000
                    } catch {
                        $settingsWarning = "Failed to save settings: $($_.Exception.Message)"
                        Write-Host "  $($C.Red)Error: $settingsWarning$($C.Rst)"
                        Start-Sleep -Seconds 2
                    }
                } else {
                    Write-Host "  $($C.Red)Invalid thread count. Please enter an integer greater than or equal to 1.$($C.Rst)"
                    Start-Sleep -Milliseconds 1200
                }
                break
            }
            '0' {
                return 'none'
            }
            default {
                Write-Host "  $($C.Red)Invalid option: `"$choiceTrimmed`".$($C.Rst)"
                Start-Sleep -Milliseconds 800
            }
        }
    }
}

# ============================================================
# BATCH EXPORT
# ============================================================
function Start-BatchExport {
    param(
        [System.Collections.Generic.List[PSCustomObject]]$EntriesToExport,
        [hashtable]$CacheData,
        [string]$ExportMode,   # 'cache-only', 'cache-and-md', 'md-from-cache'
        [switch]$ForceRefetch
    )

    $unattended = $false
    if ($ExportMode -ne 'md-from-cache') {
        Write-Host ''
        Write-Host "  $($C.Cyn)How should low-confidence TMDB matches be handled? $($C.Rst)"
        Write-Host "    $($C.Cyn)1$($C.Rst) - Prompt me to choose (Accurate)"
        Write-Host "    $($C.Cyn)2$($C.Rst) - Auto-pick top result (Unattended)"
        $matchChoice = Read-Host '  Select option'
        if ($matchChoice.Trim() -eq '2') {
            $unattended = $true
        }
    }

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

    $totalCount = $EntriesToExport.Count
    $exported = 0
    $errors = 0
    $failedList = [System.Collections.Generic.List[PSCustomObject]]::new()
    $mdLines = [System.Collections.Generic.List[string]]::new()
    $mdLines.Add("# Movie Library Report")
    $mdLines.Add("Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
    $mdLines.Add('')
    $mdLines.Add('---')
    $mdLines.Add('')

    $width = [Math]::Max(1, "$totalCount".Length)

    Clear-Host
    Write-Host ''
    Write-Host "  $($C.Dim)Press Escape at any time to cancel.$($C.Rst)"
    Write-Host ''

    for ($i = 0; $i -lt $totalCount; $i++) {
        if ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true)
            if ($key.Key -eq 'Escape') {
                Write-Host ''
                Write-Host "  $($C.Org)Batch export cancelled by user (Escape pressed).$($C.Rst)"
                Start-Sleep -Milliseconds 1200
                break
            }
        }

        $entry = $EntriesToExport[$i]
        $rel   = $entry.RelPath
        $num   = ($i + 1).ToString().PadLeft($width, '0')
        if ($rel.Contains('\')) { $leafName = $rel.Split('\')[-1] } else { $leafName = $rel }

        Show-ProgressBar -Current ($i + 1) -Total $totalCount -Label $leafName

        $details = $null

        if ($ExportMode -eq 'md-from-cache') {
            # Only use cache, don't fetch
            if ($CacheData.ContainsKey($rel)) {
                $details = $CacheData[$rel]
            }
        } else {
            # Check cache first (skipped entirely on force-refetch)
            if (-not $ForceRefetch -and $CacheData.ContainsKey($rel)) {
                $details = $CacheData[$rel]
            } else {
                # Fetch from TMDB with retry logic
                $retryCount = 0
                while ($retryCount -le $MaxRetries) {
                    $details = Resolve-TmdbMovie -FolderName $rel -Silent -Unattended:$unattended -ForceRefresh:$ForceRefetch
                    if ($details) { break }
                    # Don't retry if user explicitly skipped or cancelled
                    if ($Script:LastApiError -eq 'Cancelled by user' -or
                        $Script:LastApiError -eq '[info] Skipped by user') {
                        break
                    }
                    $retryCount++
                    if ($retryCount -le $MaxRetries) {
                        Start-Sleep -Milliseconds $RetryDelayMs
                    }
                }

                if ($details) {
                    # Preserve existing watched/queued status
                    if ($CacheData.ContainsKey($rel)) {
                        if ($CacheData[$rel].watched -eq $true) {
                            $details | Add-Member -NotePropertyName 'watched' -NotePropertyValue $true -Force
                        }
                        if ($CacheData[$rel].queued -eq $true) {
                            $details | Add-Member -NotePropertyName 'queued' -NotePropertyValue $true -Force
                        }
                    }
                    $CacheData[$rel] = $details
                } else {
                    if ($Script:LastApiError -eq "Cancelled by user") {
                        Write-Host ''
                        Write-Host "  $($C.Org)Batch export cancelled by user.$($C.Rst)"
                        Start-Sleep -Milliseconds 1200
                        break
                    }
                    $errors++
                    if ($ForceRefetch -and $CacheData.ContainsKey($rel)) {
                        # Keep the old entry (watched/queued flags intact) on a failed refetch
                        $reasonVal = "Refetch failed - old cache entry kept"
                        if ($Script:LastApiError) { $reasonVal = "Refetch failed ($($Script:LastApiError)) - old cache entry kept" }
                    } else {
                        $reasonVal = "Cancelled or not matched"
                        if ($Script:LastApiError) { $reasonVal = $Script:LastApiError }
                    }
                    $failedList.Add([PSCustomObject]@{
                        Entry  = $entry
                        Reason = $reasonVal
                    })
                }

                # Rate limit delay
                Start-Sleep -Milliseconds $BatchDelayMs
            }
        }

        # Build markdown for this movie
        if ($ExportMode -ne 'cache-only') {
            $mdLines.Add((Format-MovieMarkdown -Details $details -Number $num -FolderName $rel))
            $mdLines.Add('---')
            $mdLines.Add('')
        }

        $exported++
    }

    $stopwatch.Stop()

    Write-Host ''
    Write-Host ''

    # Save updated cache
    if ($ExportMode -ne 'md-from-cache') {
        Save-Cache -CacheData $CacheData
        if ($CacheData.Count -eq 1) { $cacheWord = 'movie' } else { $cacheWord = 'movies' }
        Write-Host "  $($C.Grn)Cache updated: $($CacheData.Count) $cacheWord cached.$($C.Rst)"
    }

    # Write markdown file
    if ($ExportMode -ne 'cache-only') {
        $reportFile = Join-Path $RootPrefix 'MovieInfoReport.md'
        $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText($reportFile, ($mdLines -join "`n"), $utf8NoBom)
        Write-Host "  $($C.Grn)Report written: $reportFile$($C.Rst)"
    }

    Write-Host "  $($C.Dim)Processed: $exported | Errors: $errors$($C.Rst)"
    $elapsed = $stopwatch.Elapsed
    if ($elapsed.TotalMinutes -ge 1) {
        $elapsedStr = '{0}m {1}s {2}ms' -f [Math]::Floor($elapsed.TotalMinutes), $elapsed.Seconds, $elapsed.Milliseconds
    } else {
        $elapsedStr = '{0}s {1}ms' -f $elapsed.Seconds, $elapsed.Milliseconds
    }
    Write-Host "  $($C.Dim)Completed in $elapsedStr$($C.Rst)"
    if ($exported -gt 0) {
        $avgMs = [Math]::Round($stopwatch.ElapsedMilliseconds / $exported)
        Write-Host "  $($C.Dim)Average: ${avgMs}ms per movie$($C.Rst)"
    }
    
    if ($failedList.Count -gt 0) {
        Write-Host ''
        Write-Host "  $($C.Red)THE FOLLOWING MOVIES FAILED TO EXPORT:$($C.Rst)"
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        foreach ($f in $failedList) {
            Write-Host "  - $($C.Wht)$($f.Entry.RelPath)$($C.Rst) : $($C.Red)$($f.Reason)$($C.Rst)"
        }
        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        Write-Host ''
        $retryChoice = Read-Host '  Would you like to retry these failed movies? (y/n)'
        if ($retryChoice.Trim() -ieq 'y') {
            # Extract just the folder entries to retry
            $retryEntries = [System.Collections.Generic.List[PSCustomObject]]::new()
            foreach ($f in $failedList) { $retryEntries.Add($f.Entry) }
            
            # Run export again for only these entries
            Start-BatchExport -EntriesToExport $retryEntries -CacheData $CacheData -ExportMode $ExportMode -ForceRefetch:$ForceRefetch
        }
    } else {
        Write-Host ''
        [void](Read-Host '  Press Enter to continue')
    }
}

# ============================================================
# SCAN FOLDERS FUNCTION
# ============================================================
function Get-NetDirectoriesRecursive {
    param(
        [string]$Path,
        [System.Collections.Generic.HashSet[string]]$ExcludeSet,
        [string[]]$ExcludeList
    )
    $results = [System.Collections.Generic.List[string]]::new()
    try {
        $subs = [System.Collections.Generic.List[string]]::new()
        foreach ($sub in [System.IO.Directory]::EnumerateDirectories($Path)) {
            $subs.Add($sub)
        }
        $sortedSubs = $subs | Sort-Object
        
        foreach ($sub in $sortedSubs) {
            $leaf = [System.IO.Path]::GetFileName($sub)
            if ($ExcludeSet.Contains($leaf) -or (Test-PartialMatch $leaf $ExcludeList)) {
                continue
            }
            $results.Add($sub)
            foreach ($child in (Get-NetDirectoriesRecursive -Path $sub -ExcludeSet $ExcludeSet -ExcludeList $ExcludeList)) {
                if ($null -ne $child) {
                    $results.Add($child)
                }
            }
        }
    } catch {
        # Ignore access denied errors
    }
    return $results
}

function Update-LibraryEntries {
    param([switch]$FirstScan)

    $warningsCount = 0
    if ($FirstScan) {
        foreach ($entry in $RecurseList) {
            $path = Join-Path $RootPrefix $entry
            if (-not (Test-Path -LiteralPath $path -PathType Container)) {
                $Host.UI.WriteErrorLine("[WARN] Recurse entry not found: `"$entry`"")
                $warningsCount++
            }
        }
        if ($warningsCount -gt 0) {
            Write-Host ''
            [void](Read-Host '  Press Enter to continue')
        }
    }

    # Prepare lookup sets for O(1) matching
    $ExcludeSet = [System.Collections.Generic.HashSet[string]]::new(
        [string[]]($script:ExcludeFolders + $IgnoreList + $RecurseSkipList),
        [System.StringComparer]::OrdinalIgnoreCase
    )

    # 1. Enumerate candidate paths in the master thread using direct .NET calls
    $candidates = [System.Collections.Generic.List[PSCustomObject]]::new()
    
    $topDirs = [System.Collections.Generic.List[string]]::new()
    try {
        foreach ($d in [System.IO.Directory]::EnumerateDirectories($RootPrefix)) {
            $topDirs.Add($d)
        }
    } catch {
        # Ignore folder enumeration errors
    }
    $sortedTopDirs = $topDirs | Sort-Object { [System.IO.Path]::GetFileName($_) }

    foreach ($dirPath in $sortedTopDirs) {
        $name = [System.IO.Path]::GetFileName($dirPath)
        if ($IgnoreSet.Contains($name) -or (Test-PartialMatch $name $IgnoreList) -or $ExcludeSet.Contains($name)) { continue }

        if ($RecurseSet.Contains($name)) {
            foreach ($sub in (Get-NetDirectoriesRecursive -Path $dirPath -ExcludeSet $ExcludeSet -ExcludeList $script:ExcludeFolders)) {
                if ($null -eq $sub) { continue }
                $leaf = [System.IO.Path]::GetFileName($sub)
                if (Test-PartialMatch $leaf $RecurseSkipList) { continue }
                $rel = $sub.Substring($RootPrefix.Length + 1)
                if (Test-PartialMatch $rel $IgnoreList) { continue }
                
                $candidates.Add([PSCustomObject]@{
                    Path = $sub
                    RelPath = $rel
                    IsRecursed = $true
                })
            }
        } else {
            $candidates.Add([PSCustomObject]@{
                Path = $dirPath
                RelPath = $name
                IsRecursed = $false
            })
        }
    }

    $newEntries = [System.Collections.Generic.List[PSCustomObject]]::new()

    # 2. Concurrency check
    if ($script:ThreadCount -gt 1) {
        $sessionState = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
        [void]$sessionState.Variables.Add((New-Object System.Management.Automation.Runspaces.SessionStateVariableEntry("VideoExtensions", $script:VideoExtensions, "Video extensions list")))
        [void]$sessionState.Variables.Add((New-Object System.Management.Automation.Runspaces.SessionStateVariableEntry("ExcludeFolders", $script:ExcludeFolders, "Exclude folders list")))

        $pool = [System.Management.Automation.Runspaces.RunspaceFactory]::CreateRunspacePool(1, $script:ThreadCount, $sessionState, $Host)
        $pool.Open()

        $jobs = [System.Collections.Generic.List[PSCustomObject]]::new()
        
        # Script block to check folder contents in parallel
        $scanBlock = {
            param([string]$Path, [string]$RelPath, [bool]$IsRecursed)
            try {
                $name = [System.IO.Path]::GetFileName($Path)
                if ($ExcludeFolders -contains $name) {
                    return $null
                }
                foreach ($seg in $Path.Split([System.IO.Path]::DirectorySeparatorChar)) {
                    if ($ExcludeFolders -contains $seg) {
                        return $null
                    }
                }

                $extSet = [System.Collections.Generic.HashSet[string]]::new(
                    [string[]]$VideoExtensions,
                    [System.StringComparer]::OrdinalIgnoreCase
                )

                $hasVideo = $false
                foreach ($file in [System.IO.Directory]::EnumerateFiles($Path)) {
                    $ext = [System.IO.Path]::GetExtension($file)
                    if ($extSet.Contains($ext)) {
                        $hasVideo = $true
                        break
                    }
                }

                if ($hasVideo) {
                    return [PSCustomObject]@{
                        RelPath = $RelPath
                        IsRecursed = $IsRecursed
                    }
                }
            } catch {
                # Ignore folder access errors
            }
            return $null
        }

        # Queue directories to process
        foreach ($candidate in $candidates) {
            $ps = [System.Management.Automation.PowerShell]::Create()
            $ps.RunspacePool = $pool
            [void]$ps.AddScript($scanBlock)
            [void]$ps.AddArgument($candidate.Path)
            [void]$ps.AddArgument($candidate.RelPath)
            [void]$ps.AddArgument($candidate.IsRecursed)
            
            $asyncResult = $ps.BeginInvoke()
            $jobs.Add([PSCustomObject]@{
                PowerShell = $ps
                AsyncResult = $asyncResult
            })
        }

        # Show Write-Progress progress bar
        $totalDirectories = $jobs.Count
        $completedDirectories = 0

        while ($completedDirectories -lt $totalDirectories) {
            $completedDirectories = 0
            foreach ($job in $jobs) {
                if ($job.AsyncResult.IsCompleted) {
                    $completedDirectories++
                }
            }

            if ($totalDirectories -gt 0) {
                Write-Progress -Activity "Scanning Movie Folders" `
                               -Status "Inspected $completedDirectories of $totalDirectories folders" `
                               -PercentComplete (($completedDirectories / $totalDirectories) * 100)
            }

            if ($completedDirectories -lt $totalDirectories) {
                Start-Sleep -Milliseconds 100
            }
        }
        Write-Progress -Activity "Scanning Movie Folders" -Completed

        # Harvest results and dispose PowerShell instances
        foreach ($job in $jobs) {
            try {
                $res = $job.PowerShell.EndInvoke($job.AsyncResult)
                if ($null -ne $res) {
                    foreach ($val in $res) {
                        if ($null -ne $val) {
                            $newEntries.Add($val)
                        }
                    }
                }
            } catch {
                # Ignore errors in thread pool execution
            } finally {
                $job.PowerShell.Dispose()
            }
        }

        $pool.Close()
        $pool.Dispose()

    } else {
        # Sequential Fallback (ThreadCount == 1)
        # Bypass all runspace overhead and process directories sequentially using optimized .NET I/O.
        # Note: Single-threaded mode is recommended for single-core environments to avoid context-switching bottlenecks.
        
        $extSet = [System.Collections.Generic.HashSet[string]]::new(
            [string[]]$script:VideoExtensions,
            [System.StringComparer]::OrdinalIgnoreCase
        )

        foreach ($candidate in $candidates) {
            try {
                $hasVideo = $false
                foreach ($file in [System.IO.Directory]::EnumerateFiles($candidate.Path)) {
                    $ext = [System.IO.Path]::GetExtension($file)
                    if ($extSet.Contains($ext)) {
                        $hasVideo = $true
                        break
                    }
                }

                if ($hasVideo) {
                    $newEntries.Add([PSCustomObject]@{
                        RelPath = $candidate.RelPath
                        IsRecursed = $candidate.IsRecursed
                    })
                }
            } catch {
                # Ignore folder access errors
            }
        }
    }

    return $newEntries
}

# SCAN FOLDERS ON STARTUP
# ============================================================
Write-Host ''
Write-Host "$($C.Cyn)$($C.Bld)  MOVIE INFO BROWSER$($C.Rst)"
Write-Host "$($C.Prp)  ══════════════════════════════════════════════════════════$($C.Rst)"
Write-Host "$($C.Dim)  Scanning movie library...$($C.Rst)"
Write-Host ''

$Entries = Update-LibraryEntries -FirstScan
$Total = $Entries.Count

if ($Total -eq 0) {
    Write-Host "$($C.Red)  No movie folders found in: $RootPrefix$($C.Rst)"
    Write-Host "$($C.Dim)  Make sure this script is placed in your movie library root.$($C.Rst)"
    [void](Read-Host 'Press Enter to close . . .')
    exit 0
}

# ============================================================
# LOAD CACHE & SHOW STARTUP DASHBOARD
# ============================================================
$Cache = Load-Cache

# Check for queued movies missing on disk
$existingPaths = @{}
foreach ($e in $Entries) {
    if ($e.RelPath) { $existingPaths[$e.RelPath] = $true }
}
$missingQueued = @()
foreach ($key in $Cache.Keys) {
    if ($Cache[$key].queued -eq $true -and -not $existingPaths.ContainsKey($key)) {
        $missingQueued += $key
    }
}
if ($missingQueued.Count -gt 0) {
    Write-Host ''
    Write-Host "  $($C.Red)$($C.Bld)WARNING: Queued movies are missing from your library!$($C.Rst)"
    Write-Host '  The following queued movies are no longer on disk:'
    foreach ($m in $missingQueued) {
        if ($Cache[$m].title) { $title = $Cache[$m].title } else { $title = $m }
        Write-Host "    - $($C.Wht)$title$($C.Rst) $($C.Dim)($m)$($C.Rst)"
    }
    Write-Host ''
    $queueChoice = Read-Host '  Press [c] to remove these from the queue (flag only, cache entries kept), or [Enter] to continue'
    if ($null -ne $queueChoice -and $queueChoice.Trim() -ieq 'c') {
        foreach ($m in $missingQueued) {
            $Cache[$m] | Add-Member -NotePropertyName 'queued' -NotePropertyValue $false -Force
        }
        Save-Cache -CacheData $Cache
        Write-Host "  $($C.Grn)Missing movies cleared from queue.$($C.Rst)"
        Start-Sleep -Milliseconds 1200
    }
}

# Check for watched movies missing on disk
$missingWatched = @()
foreach ($key in $Cache.Keys) {
    if ($Cache[$key].watched -eq $true -and -not $existingPaths.ContainsKey($key)) {
        $missingWatched += $key
    }
}
if ($missingWatched.Count -gt 0) {
    Write-Host ''
    Write-Host "  $($C.Red)$($C.Bld)WARNING: Watched movies are missing from your library!$($C.Rst)"
    Write-Host '  The following watched movies are no longer on disk:'
    foreach ($m in $missingWatched) {
        if ($Cache[$m].title) { $title = $Cache[$m].title } else { $title = $m }
        Write-Host "    - $($C.Wht)$title$($C.Rst) $($C.Dim)($m)$($C.Rst)"
    }
    Write-Host ''
    $watchChoice = Read-Host '  Press [c] to unwatch these movies (flag only, cache entries kept), or [Enter] to continue'
    if ($null -ne $watchChoice -and $watchChoice.Trim() -ieq 'c') {
        foreach ($m in $missingWatched) {
            $Cache[$m] | Add-Member -NotePropertyName 'watched' -NotePropertyValue $false -Force
        }
        Save-Cache -CacheData $Cache
        Write-Host "  $($C.Grn)Missing movies removed from watched list.$($C.Rst)"
        Start-Sleep -Milliseconds 1200
    }
}

$dashResult = Show-StartupDashboard -TotalMovies $Total -CacheData $Cache -AllEntries $Entries
if ($dashResult -eq 'exit') {
    Write-Host ''
    Write-Host "$($C.Dim)  Goodbye!$($C.Rst)"
    Write-Host ''
    exit 0
} elseif ($dashResult.StartsWith('import:')) {
    $dashImportPath = $dashResult.Substring('import:'.Length)
    Show-ListImportMenu -FilePath $dashImportPath -CacheData $Cache -AllEntries $Entries
}

# ============================================================
# STATE VARIABLES
# ============================================================
$CurrentPage     = 1
$MultiSelectMode = $false
$SelectedMovies  = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
$FilterType      = 'none'
$FilterValue     = ''
$FilterLabel     = ''
$SortType        = 'name-asc'
$SortLabel       = 'Name A-Z'
$NeedsRefresh    = $true
$SkipRender      = $false
$DisplayEntries  = $null
$SuppressDelay   = $false
$script:FilterClearedMessage = $false

# ============================================================
# MAIN INTERACTIVE LOOP
# ============================================================
while ($true) {
    try {

    if ($SkipRender) {
        # Previous command was a no-op (view did not change) -
        # just re-ask at the prompt without redrawing the whole list.
        $SkipRender = $false
        Write-Host -NoNewline '  Enter choice: '
        $userInput = Read-Host
    } else {

        # Rebuild display entries if needed
        if ($NeedsRefresh) {
            $Entries = Update-LibraryEntries
            $Total = $Entries.Count

            # Prune deleted movies from multi-select set ($SelectedMovies)
            if ($SelectedMovies.Count -gt 0) {
                $toRemoveFromSel = @()
                foreach ($selRel in $SelectedMovies) {
                    $exists = $false
                    foreach ($ent in $Entries) {
                        if ($ent.RelPath -eq $selRel) {
                            $exists = $true
                            break
                        }
                    }
                    if (-not $exists) {
                        $toRemoveFromSel += $selRel
                    }
                }
                foreach ($rem in $toRemoveFromSel) {
                    [void]$SelectedMovies.Remove($rem)
                }
            }

            $filtered = Get-FilteredEntries -AllEntries $Entries -FilterType $FilterType -FilterValue $FilterValue -CacheData $Cache
            $DisplayEntries = Get-SortedEntries -EntriesToSort $filtered -SortType $SortType -CacheData $Cache
            if ($DisplayEntries.Count -eq 0 -and $FilterType -ne 'none') {
                $FilterType  = 'none'
                $FilterValue = ''
                $FilterLabel = ''
                $CurrentPage = 1
                $filtered = Get-FilteredEntries -AllEntries $Entries -FilterType $FilterType -FilterValue $FilterValue -CacheData $Cache
                $DisplayEntries = Get-SortedEntries -EntriesToSort $filtered -SortType $SortType -CacheData $Cache
                $script:FilterClearedMessage = $true
            }
            $NeedsRefresh = $false
        }

        $dispTotal  = $DisplayEntries.Count
        $dispWidth  = [Math]::Max(1, "$dispTotal".Length)
        $TotalPages = [Math]::Max(1, [Math]::Ceiling($dispTotal / $PageSize))
        if ($CurrentPage -gt $TotalPages) { $CurrentPage = $TotalPages }

        # --- Display current page ---
        Clear-Host
        Write-Host ''

        # Header
        if ($dispTotal -eq 1) { $dispWord = 'movie' } else { $dispWord = 'movies' }
        $headerRight = "$($C.Dim)$dispTotal"
        if ($FilterType -ne 'none') { $headerRight += " (filtered from $Total)" }
        $headerRight += " $dispWord$($C.Rst)"
        Write-Host "  $($C.Cyn)$($C.Bld)  MOVIE INFO BROWSER$($C.Rst)              $headerRight"
        Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"

        # Show active filter/sort
        $statusParts = @()
        if ($FilterType -ne 'none') { $statusParts += "$($C.Ylw)Filter: $FilterLabel$($C.Rst)" }
        if ($SortType -ne 'name-asc') { $statusParts += "$($C.Ylw)Sort: $SortLabel$($C.Rst)" }
        if ($statusParts.Count -gt 0) {
            Write-Host "  $($statusParts -join '  |  ')"
        }

        if ($script:FilterClearedMessage) {
            Write-Host "  $($C.Org)  Filter cleared - no movies matched the previous filter.$($C.Rst)"
            Write-Host ''
            $script:FilterClearedMessage = $false
        }

        # Multi-select bar
        if ($MultiSelectMode) {
            Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
            Write-Host "  $($C.Org)$($C.Bld)MULTI-SELECT MODE$($C.Rst)                          $($C.Org)$($SelectedMovies.Count) selected$($C.Rst)"
            if ($SelectedMovies.Count -gt 0) {
                Write-Host "  $($C.Cyn)Selected movies:$($C.Rst)"
                $sortedSelList = [System.Collections.Generic.List[PSCustomObject]]::new()
                foreach ($selRel in $SelectedMovies) {
                    $num = 999999
                    $isRec = $false
                    for ($j = 0; $j -lt $DisplayEntries.Count; $j++) {
                        if ($DisplayEntries[$j].RelPath -eq $selRel) {
                            $num = $j + 1
                            $isRec = $DisplayEntries[$j].IsRecursed
                            break
                        }
                    }
                    if ($num -eq 999999) {
                        foreach ($ent in $Entries) {
                            if ($ent.RelPath -eq $selRel) {
                                $isRec = $ent.IsRecursed
                                break
                            }
                        }
                    }
                    $sortedSelList.Add([PSCustomObject]@{ RelPath = $selRel; Num = $num; IsRecursed = $isRec })
                }
                $sortedSelList = @($sortedSelList | Sort-Object Num)

                foreach ($item in $sortedSelList) {
                    $num = $item.Num
                    $selRel = $item.RelPath
                    $isRec = $item.IsRecursed

                    if ($num -ne 999999) {
                        $numStr = $num.ToString().PadLeft($dispWidth, '0')
                        Write-Host -NoNewline "    $($C.Grn)[$numStr]$($C.Rst) - "
                    } else {
                        Write-Host -NoNewline "    $($C.Dim)[--]$($C.Rst) - "
                    }

                    if ($isRec) {
                        Write-Host (Format-ColorizedPath $selRel)
                    } else {
                        Write-Host "$($C.Grn)$selRel$($C.Rst)"
                    }
                }
            }
            Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
        }

        Write-Host ''

        # Movie list
        $useAnsiDelay = ($script:RenderDelayMs -gt 0 -and -not $NoAnsi -and $dispTotal -gt 0 -and -not $script:SuppressDelay)

        if ($useAnsiDelay) {
            $startIdx = ($CurrentPage - 1) * $PageSize
            $endIdx   = [Math]::Min($startIdx + $PageSize - 1, $dispTotal - 1)
            $numSlots = $endIdx - $startIdx + 1

            # 1. Print placeholders to reserve height
            for ($s = 0; $s -lt $numSlots; $s++) {
                Write-Host "  $($C.Dim)[Loading...]$($C.Rst)"
            }

            # 2. Print bottom UI elements
            Write-Host ''
            Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
            Write-Host "  $($C.Dim)Page $CurrentPage of $TotalPages$($C.Rst)"
            Write-Host ''

            # Help bar
            if ($MultiSelectMode) {
                $actions = @()
                $actions += "$($C.Cyn)[#]$($C.Rst) Toggle"
                $actions += "$($C.Cyn)[Go]$($C.Rst) Confirm"
                $actions += "$($C.Cyn)[E]$($C.Rst)xport Info Sel"
                $actions += "Toggle $($C.Cyn)[Q]$($C.Rst)ueued"
                $actions += "Toggle $($C.Cyn)[W]$($C.Rst)atched"
                if ($CurrentPage -gt 1) { $actions += "$($C.Cyn)[First]$($C.Rst)" } else { $actions += "$($C.Dim)[First]$($C.Rst)" }
                if ($CurrentPage -gt 1) { $actions += "$($C.Cyn)[P]$($C.Rst)rev" } else { $actions += "$($C.Dim)[P]rev$($C.Rst)" }
                if ($CurrentPage -lt $TotalPages) { $actions += "$($C.Cyn)[N]$($C.Rst)ext" } else { $actions += "$($C.Dim)[N]ext$($C.Rst)" }
                if ($CurrentPage -lt $TotalPages) { $actions += "$($C.Cyn)[Last]$($C.Rst)" } else { $actions += "$($C.Dim)[Last]$($C.Rst)" }
                $actions += "$($C.Cyn)[0]$($C.Rst) Cancel"
                Write-Host "  $($actions -join '  |  ')"
            } else {
                $line1 = @()
                $line1 += "$($C.Cyn)[#]$($C.Rst) Select"
                $line1 += "$($C.Cyn)[M]$($C.Rst)ulti"
                $line1 += "$($C.Cyn)[F]$($C.Rst)ilter"
                $line1 += "$($C.Cyn)[So]$($C.Rst)rt"
                $line1 += "$($C.Cyn)[R]$($C.Rst)and"
                $line1 += "$($C.Cyn)[St]$($C.Rst)ats"
                $line1 += "$($C.Cyn)[E]$($C.Rst)xport Info"
                $line1 += "$($C.Cyn)[Q]$($C.Rst)ueue"
                $line1 += "$($C.Cyn)[W]$($C.Rst)atched"
                $line1 += "$($C.Cyn)[Se]$($C.Rst)ttings"
                $line1 += "$($C.Cyn)[?]$($C.Rst) Help"
                Write-Host "  $($line1 -join '  |  ')"

                $line2 = @()
                if ($CurrentPage -gt 1) { $line2 += "$($C.Cyn)[First]$($C.Rst)" } else { $line2 += "$($C.Dim)[First]$($C.Rst)" }
                if ($CurrentPage -gt 1) { $line2 += "$($C.Cyn)[P]$($C.Rst)rev" } else { $line2 += "$($C.Dim)[P]rev$($C.Rst)" }
                if ($CurrentPage -lt $TotalPages) { $line2 += "$($C.Cyn)[N]$($C.Rst)ext" } else { $line2 += "$($C.Dim)[N]ext$($C.Rst)" }
                if ($CurrentPage -lt $TotalPages) { $line2 += "$($C.Cyn)[Last]$($C.Rst)" } else { $line2 += "$($C.Dim)[Last]$($C.Rst)" }
                if ($FilterType -ne 'none') { $exitLabel = "Clear Filter" } else { $exitLabel = "Main Menu" }
                $line2 += "$($C.Cyn)[0]$($C.Rst) $exitLabel"
                Write-Host "  $($line2 -join '  |  ')"
            }

            Write-Host ''
            Write-Host -NoNewline '  Enter choice: '

            # 3. Position cursor back to the first movie line
            $offset = 7
            if ($MultiSelectMode) { $offset = 6 }
            $linesToMoveUp = $numSlots + $offset
            $e = [char]0x1B
            Write-Host -NoNewline "$e[$($linesToMoveUp)A$e[1G"

            # 4. Print movie entries line-by-line with delay
            for ($i = $startIdx; $i -le $endIdx; $i++) {
                $entry = $DisplayEntries[$i]
                $num   = ($i + 1).ToString().PadLeft($dispWidth, '0')
                $rel   = $entry.RelPath

                $indicators = ''
                if ($MultiSelectMode -and $SelectedMovies.Contains($rel)) {
                    $indicators += " $($C.Org)[+]$($C.Rst)"
                }
                if ($Cache.ContainsKey($rel)) {
                    $indicators += " $($C.Dim)[cached]$($C.Rst)"
                    if ($Cache[$rel].watched -eq $true) {
                        $indicators += " $($C.Grn)[W]$($C.Rst)"
                    }
                    if ($Cache[$rel].queued -eq $true) {
                        $indicators += " $($C.Ylw)[Q]$($C.Rst)"
                    }
                } else {
                    $indicators += " $($C.Red)[Uncached]$($C.Rst)"
                }

                # Clear line first
                Write-Host -NoNewline "$e[K"

                if ($entry.IsRecursed) {
                    $colored = Format-ColorizedPath $rel
                    Write-Host "  $($C.Org)$num$($C.Rst) - $colored$indicators"
                } else {
                    Write-Host "  $($C.Grn)$num$($C.Rst) - $($C.Grn)$rel$($C.Rst)$indicators"
                }

                Start-Sleep -Milliseconds $script:RenderDelayMs
            }

            # 5. Position cursor back to bottom prompt
            if ($MultiSelectMode) { $linesToMoveDown = 6 } else { $linesToMoveDown = 7 }
            Write-Host -NoNewline "$e[$($linesToMoveDown)B"

            # 6. Redraw the prompt line (cursor is at column 1 after the cursor move,
            #    so user input would otherwise overwrite the prompt text)
            Write-Host -NoNewline "$e[K  Enter choice: "
            $userInput = Read-Host
        } else {
            # Standard sequential printing (no delay or ANSI disabled)
            if ($dispTotal -eq 0) {
                Write-Host "  $($C.Dim)  No movies match the current filter.$($C.Rst)"
            } else {
                $startIdx = ($CurrentPage - 1) * $PageSize
                $endIdx   = [Math]::Min($startIdx + $PageSize - 1, $dispTotal - 1)

                for ($i = $startIdx; $i -le $endIdx; $i++) {
                    $entry = $DisplayEntries[$i]
                    $num   = ($i + 1).ToString().PadLeft($dispWidth, '0')
                    $rel   = $entry.RelPath

                    $indicators = ''
                    if ($MultiSelectMode -and $SelectedMovies.Contains($rel)) {
                        $indicators += " $($C.Org)[+]$($C.Rst)"
                    }
                    if ($Cache.ContainsKey($rel)) {
                        $indicators += " $($C.Dim)[cached]$($C.Rst)"
                        if ($Cache[$rel].watched -eq $true) {
                            $indicators += " $($C.Grn)[W]$($C.Rst)"
                        }
                        if ($Cache[$rel].queued -eq $true) {
                            $indicators += " $($C.Ylw)[Q]$($C.Rst)"
                        }
                    } else {
                        $indicators += " $($C.Red)[Uncached]$($C.Rst)"
                    }

                    if ($entry.IsRecursed) {
                        $colored = Format-ColorizedPath $rel
                        Write-Host "  $($C.Org)$num$($C.Rst) - $colored$indicators"
                    } else {
                        Write-Host "  $($C.Grn)$num$($C.Rst) - $($C.Grn)$rel$($C.Rst)$indicators"
                    }
                }
            }

            Write-Host ''
            Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
            Write-Host "  $($C.Dim)Page $CurrentPage of $TotalPages$($C.Rst)"
            Write-Host ''

            if ($MultiSelectMode) {
                $actions = @()
                $actions += "$($C.Cyn)[#]$($C.Rst) Toggle"
                $actions += "$($C.Cyn)[Go]$($C.Rst) Confirm"
                $actions += "$($C.Cyn)[E]$($C.Rst)xport Info Sel"
                $actions += "Toggle $($C.Cyn)[Q]$($C.Rst)ueued"
                $actions += "Toggle $($C.Cyn)[W]$($C.Rst)atched"
                if ($CurrentPage -gt 1) { $actions += "$($C.Cyn)[First]$($C.Rst)" } else { $actions += "$($C.Dim)[First]$($C.Rst)" }
                if ($CurrentPage -gt 1) { $actions += "$($C.Cyn)[P]$($C.Rst)rev" } else { $actions += "$($C.Dim)[P]rev$($C.Rst)" }
                if ($CurrentPage -lt $TotalPages) { $actions += "$($C.Cyn)[N]$($C.Rst)ext" } else { $actions += "$($C.Dim)[N]ext$($C.Rst)" }
                if ($CurrentPage -lt $TotalPages) { $actions += "$($C.Cyn)[Last]$($C.Rst)" } else { $actions += "$($C.Dim)[Last]$($C.Rst)" }
                $actions += "$($C.Cyn)[0]$($C.Rst) Cancel"
                Write-Host "  $($actions -join '  |  ')"
            } else {
                $line1 = @()
                $line1 += "$($C.Cyn)[#]$($C.Rst) Select"
                $line1 += "$($C.Cyn)[M]$($C.Rst)ulti"
                $line1 += "$($C.Cyn)[F]$($C.Rst)ilter"
                $line1 += "$($C.Cyn)[So]$($C.Rst)rt"
                $line1 += "$($C.Cyn)[R]$($C.Rst)and"
                $line1 += "$($C.Cyn)[St]$($C.Rst)ats"
                $line1 += "$($C.Cyn)[E]$($C.Rst)xport Info"
                $line1 += "$($C.Cyn)[Q]$($C.Rst)ueue"
                $line1 += "$($C.Cyn)[W]$($C.Rst)atched"
                $line1 += "$($C.Cyn)[Se]$($C.Rst)ttings"
                $line1 += "$($C.Cyn)[?]$($C.Rst) Help"
                Write-Host "  $($line1 -join '  |  ')"

                $line2 = @()
                if ($CurrentPage -gt 1) { $line2 += "$($C.Cyn)[First]$($C.Rst)" } else { $line2 += "$($C.Dim)[First]$($C.Rst)" }
                if ($CurrentPage -gt 1) { $line2 += "$($C.Cyn)[P]$($C.Rst)rev" } else { $line2 += "$($C.Dim)[P]rev$($C.Rst)" }
                if ($CurrentPage -lt $TotalPages) { $line2 += "$($C.Cyn)[N]$($C.Rst)ext" } else { $line2 += "$($C.Dim)[N]ext$($C.Rst)" }
                if ($CurrentPage -lt $TotalPages) { $line2 += "$($C.Cyn)[Last]$($C.Rst)" } else { $line2 += "$($C.Dim)[Last]$($C.Rst)" }
                if ($FilterType -ne 'none') { $exitLabel = "Clear Filter" } else { $exitLabel = "Main Menu" }
                $line2 += "$($C.Cyn)[0]$($C.Rst) $exitLabel"
                Write-Host "  $($line2 -join '  |  ')"
            }

            Write-Host ''
            Write-Host -NoNewline '  Enter choice: '
            $userInput = Read-Host
        }
    }

    $script:SuppressDelay = $false

    if ($null -eq $userInput) { break }
    $inputTrimmed = $userInput.Trim()

    # ========== NAVIGATION ==========
    if ($inputTrimmed -ieq 'n' -or $inputTrimmed -ieq 'next') {
        if ($CurrentPage -lt $TotalPages) { $CurrentPage++ }
        else { Write-Host ''; Write-Host "$($C.Red)  Already on the last page.$($C.Rst)"; $SkipRender = $true }
        continue
    }
    if ($inputTrimmed -ieq 'p' -or $inputTrimmed -ieq 'prev') {
        if ($CurrentPage -gt 1) { $CurrentPage-- }
        else { Write-Host ''; Write-Host "$($C.Red)  Already on the first page.$($C.Rst)"; $SkipRender = $true }
        continue
    }
    if ($inputTrimmed -ieq 'first') {
        if ($CurrentPage -gt 1) { $CurrentPage = 1 }
        else { Write-Host ''; Write-Host "$($C.Red)  Already on the first page.$($C.Rst)"; $SkipRender = $true }
        continue
    }
    if ($inputTrimmed -ieq 'last') {
        if ($CurrentPage -lt $TotalPages) { $CurrentPage = $TotalPages }
        else { Write-Host ''; Write-Host "$($C.Red)  Already on the last page.$($C.Rst)"; $SkipRender = $true }
        continue
    }

    # ========== EXIT / BACK ==========
    if ($inputTrimmed -eq '0') {
        if ($MultiSelectMode) {
            # Cancel multi-select
            $MultiSelectMode = $false
            $SelectedMovies.Clear()
            continue
        }
        
        # If there is an active filter, clear it first
        if ($FilterType -ne 'none') {
            $FilterType  = 'none'
            $FilterValue = ''
            $FilterLabel = ''
            $CurrentPage = 1
            $NeedsRefresh = $true
            Write-Host ''
            Write-Host "  $($C.Grn)Filter cleared. Returning to full list.$($C.Rst)"
            Start-Sleep -Milliseconds 800
            continue
        }
        
        # Go back to dashboard hub
        $Entries = Update-LibraryEntries
        $Total = $Entries.Count
        $dashResult = Show-StartupDashboard -TotalMovies $Total -CacheData $Cache -AllEntries $Entries
        if ($dashResult -eq 'exit') {
            Write-Host ''
            Write-Host "$($C.Dim)  Goodbye!$($C.Rst)"
            Write-Host ''
            break
        } elseif ($dashResult.StartsWith('import:')) {
            $dashImportPath = $dashResult.Substring('import:'.Length)
            Show-ListImportMenu -FilePath $dashImportPath -CacheData $Cache -AllEntries $Entries
        }
        $NeedsRefresh = $true
        continue
    }

    # ========== HELP ==========
    if ($inputTrimmed -ieq '?' -or $inputTrimmed -ieq 'h' -or $inputTrimmed -ieq 'help') {
        Show-HelpScreen -MenuName 'Main'
        continue
    }

    # ========== DRAG & DROP IMPORT (works at the main prompt) ==========
    $droppedFile = Get-DroppedJsonPath $inputTrimmed
    if ($droppedFile) {
        $Entries = Update-LibraryEntries
        $Total = $Entries.Count
        Show-ListImportMenu -FilePath $droppedFile -CacheData $Cache -AllEntries $Entries
        $NeedsRefresh = $true
        continue
    }

    # ========== NON-MULTISELECT COMMANDS ==========
    if (-not $MultiSelectMode) {

        # --- Multi-select toggle ---
        if ($inputTrimmed -ieq 'm' -or $inputTrimmed -ieq 'multi') {
            $MultiSelectMode = $true
            $SelectedMovies.Clear()
            continue
        }

        # --- Filter ---
        if ($inputTrimmed -ieq 'f' -or $inputTrimmed -ieq 'filter') {
            $filterResult = Show-FilterMenu -AllEntries $Entries -CacheData $Cache
            $FilterType  = $filterResult.Type
            $FilterValue = $filterResult.Value
            $FilterLabel = $filterResult.Label
            $CurrentPage = 1
            $NeedsRefresh = $true
            continue
        }

        # --- Sort ---
        if ($inputTrimmed -ieq 'so' -or $inputTrimmed -ieq 'sort') {
            $sortResult = Show-SortMenu
            if ($null -ne $sortResult) {
                $SortType  = $sortResult.Type
                $SortLabel = $sortResult.Label
                $CurrentPage = 1
                $NeedsRefresh = $true
            }
            continue
        }

        # --- Random ---
        if ($inputTrimmed -ieq 'r' -or $inputTrimmed -ieq 'rand' -or $inputTrimmed -ieq 'random') {
            if ($dispTotal -eq 0) {
                Write-Host ''
                Write-Host "$($C.Red)  No movies in current view to pick from.$($C.Rst)"
                $script:SuppressDelay = $true
                Start-Sleep -Milliseconds 1200
                continue
            }
            $randIdx = Get-Random -Minimum 0 -Maximum $dispTotal
            $randEntry = $DisplayEntries[$randIdx]
            $randRel = $randEntry.RelPath
            if ($randRel.Contains('\')) { $randLeaf = $randRel.Split('\')[-1] } else { $randLeaf = $randRel }
            Write-Host ''
            Write-Host "  $($C.Org)  Random pick: $($C.Wht)$randLeaf$($C.Rst)"
            Start-Sleep -Milliseconds 1200
            # Fall through to detail view below by setting inputTrimmed
            $inputTrimmed = ($randIdx + 1).ToString()
            # Don't continue — let it fall through to the number handler
        }

        # --- Stats ---
        if ($inputTrimmed -ieq 'st' -or $inputTrimmed -ieq 'stats' -or $inputTrimmed -ieq 'statistics') {
            $Entries = Update-LibraryEntries
            $Total = $Entries.Count
            while ($true) {
                $statsResult = Show-Statistics -AllEntries $Entries -CacheData $Cache
                if ($statsResult -eq 'run-export') {
                    Start-BatchExport -EntriesToExport $Entries -CacheData $Cache -ExportMode 'cache-only'
                    # Loop back to show refreshed stats
                } else {
                    break
                }
            }
            $NeedsRefresh = $true
            continue
        }

        # --- Queue ---
        if ($inputTrimmed -ieq 'q' -or $inputTrimmed -ieq 'queue') {
            $Entries = Update-LibraryEntries
            $Total = $Entries.Count
            Show-QueueView -AllEntries $Entries -CacheData $Cache
            continue
        }

        # --- Watched list ---
        if ($inputTrimmed -ieq 'w' -or $inputTrimmed -ieq 'watched') {
            $Entries = Update-LibraryEntries
            $Total = $Entries.Count
            Show-WatchedView -AllEntries $Entries -CacheData $Cache
            continue
        }

        # --- Settings ---
        if ($inputTrimmed -ieq 'se' -or $inputTrimmed -ieq 'set' -or $inputTrimmed -ieq 'settings') {
            $Entries = Update-LibraryEntries
            $Total = $Entries.Count
            $settingsResult = Show-SettingsMenu -CacheData $Cache -AllEntries $Entries
            if ($settingsResult -eq 'clear-all') {
                # Remove only entries that are NOT watched or queued
                $preservedCount = 0
                $removedCount = 0
                foreach ($key in @($Cache.Keys)) {
                    $entry = $Cache[$key]
                    if ($entry.watched -eq $true -or $entry.queued -eq $true) {
                        $preservedCount++
                    } else {
                        $Cache.Remove($key)
                        $removedCount++
                    }
                }
                Save-Cache -CacheData $Cache
                Write-Host "  $($C.Grn)  Cache cleared: $removedCount entries removed. $preservedCount watched/queued movie(s) were kept.$($C.Rst)"
                Start-Sleep -Milliseconds 1200
                $NeedsRefresh = $true
            } elseif ($settingsResult.StartsWith('clear-specific:')) {
                $keysToRemove = $settingsResult.Substring('clear-specific:'.Length) -split '\|'
                foreach ($key in $keysToRemove) {
                    if ($Cache.ContainsKey($key)) { $Cache.Remove($key) }
                }
                Save-Cache -CacheData $Cache
                Write-Host "  $($C.Grn)  Cleared $($keysToRemove.Count) cache entries.$($C.Rst)"
                Start-Sleep -Milliseconds 800
                $NeedsRefresh = $true
            } elseif ($settingsResult.StartsWith('rematch:')) {
                $rematchRel = $settingsResult.Substring('rematch:'.Length)
                # Preserve existing watched/queued before wiping cache entry
                $oldEntry = $null
                if ($Cache.ContainsKey($rematchRel)) {
                    $oldEntry = $Cache[$rematchRel]
                    $Cache.Remove($rematchRel)
                }
                $newDetails = Resolve-TmdbMovie -FolderName $rematchRel -ForceRefresh
                if ($newDetails) {
                    if ($oldEntry -and $oldEntry.watched -eq $true) { $newDetails | Add-Member -NotePropertyName 'watched' -NotePropertyValue $true -Force }
                    if ($oldEntry -and $oldEntry.queued -eq $true)  { $newDetails | Add-Member -NotePropertyName 'queued'  -NotePropertyValue $true -Force }
                    $Cache[$rematchRel] = $newDetails
                    Save-Cache -CacheData $Cache
                    Write-Host "  $($C.Grn)  Re-matched: $($newDetails.title)$($C.Rst)"
                    Start-Sleep -Milliseconds 800
                } else {
                    # User cancelled — restore old entry if it existed
                    if ($null -ne $oldEntry) {
                        $Cache[$rematchRel] = $oldEntry
                    }
                    Write-Host "  $($C.Org)  Re-match cancelled. Original cache entry retained.$($C.Rst)"
                    Start-Sleep -Milliseconds 800
                }
                $NeedsRefresh = $true
            }
            continue
        }

        # --- Export ---
        if ($inputTrimmed -ieq 'e' -or $inputTrimmed -ieq 'export') {
            $Entries = Update-LibraryEntries
            $Total = $Entries.Count
            while ($true) {
                Clear-Host
                Write-Host ''
                Write-Host "  $($C.Cyn)$($C.Bld)  BATCH EXPORT$($C.Rst)"
                Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"
                Write-Host ''
                Write-Host "  $($C.Cyn)1$($C.Rst) - Update cache only (fetch uncached movies -> JSON)"
                Write-Host "  $($C.Cyn)2$($C.Rst) - Update cache AND generate MovieInfoReport.md"
                Write-Host "  $($C.Cyn)3$($C.Rst) - Generate MovieInfoReport.md from existing cache only"
                Write-Host "  $($C.Cyn)0$($C.Rst) - Cancel"
                Write-Host ''
                Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
                Write-Host ''
                $exportChoice = Read-Host '  Select export mode'
                if ($null -eq $exportChoice) { break }
                $exportChoiceTrimmed = $exportChoice.Trim()
                if ($exportChoiceTrimmed -eq '0') { break }

                $validChoice = $false
                switch ($exportChoiceTrimmed) {
                    '1' {
                        $validChoice = $true
                        while ($true) {
                            $useCachePrompt = Read-Host '  Use cached data for already-fetched movies? (y/n - n refetches all, watched/queued flags are preserved)'
                            if ($null -eq $useCachePrompt) { $useCacheTrimmed = '' } else { $useCacheTrimmed = $useCachePrompt.Trim().ToLower() }
                            if ($useCacheTrimmed -eq 'y' -or $useCacheTrimmed -eq 'yes') { $forceRefetch = $false; break }
                            if ($useCacheTrimmed -eq 'n' -or $useCacheTrimmed -eq 'no')  { $forceRefetch = $true;  break }
                            if ($useCacheTrimmed -eq '0') { $forceRefetch = $null; break }  # cancel back to export menu
                            Write-Host "  $($C.Red)  Please enter y, n, or 0 to cancel.$($C.Rst)"
                        }
                        if ($null -eq $forceRefetch) { break }  # user cancelled the cache prompt
                        $forceRefetch = [bool]$forceRefetch
                        Start-BatchExport -EntriesToExport $Entries -CacheData $Cache -ExportMode 'cache-only' -ForceRefetch:$forceRefetch
                        $NeedsRefresh = $true
                    }
                    '2' {
                        $validChoice = $true
                        while ($true) {
                            $useCachePrompt = Read-Host '  Use cached data for already-fetched movies? (y/n - n refetches all, watched/queued flags are preserved)'
                            if ($null -eq $useCachePrompt) { $useCacheTrimmed = '' } else { $useCacheTrimmed = $useCachePrompt.Trim().ToLower() }
                            if ($useCacheTrimmed -eq 'y' -or $useCacheTrimmed -eq 'yes') { $forceRefetch = $false; break }
                            if ($useCacheTrimmed -eq 'n' -or $useCacheTrimmed -eq 'no')  { $forceRefetch = $true;  break }
                            if ($useCacheTrimmed -eq '0') { $forceRefetch = $null; break }  # cancel back to export menu
                            Write-Host "  $($C.Red)  Please enter y, n, or 0 to cancel.$($C.Rst)"
                        }
                        if ($null -eq $forceRefetch) { break }  # user cancelled the cache prompt
                        $forceRefetch = [bool]$forceRefetch
                        Start-BatchExport -EntriesToExport $Entries -CacheData $Cache -ExportMode 'cache-and-md' -ForceRefetch:$forceRefetch
                        $NeedsRefresh = $true
                    }
                    '3' {
                        $validChoice = $true
                        Start-BatchExport -EntriesToExport $Entries -CacheData $Cache -ExportMode 'md-from-cache'
                    }
                    default {
                        Write-Host "  $($C.Red)Invalid option: `"$exportChoiceTrimmed`".$($C.Rst)"
                        Start-Sleep -Milliseconds 1000
                    }
                }
                if ($validChoice) {
                    break
                }
            }
            continue
        }
    }

    # ========== MULTI-SELECT COMMANDS ==========
    if ($MultiSelectMode) {

        # --- Go (confirm selection) ---
        if ($inputTrimmed -ieq 'go') {
            if ($SelectedMovies.Count -eq 0) {
                Write-Host ''
                Write-Host "$($C.Red)  No movies selected. Pick some numbers first.$($C.Rst)"
                $script:SuppressDelay = $true
                Start-Sleep -Milliseconds 1200
                continue
            }

            # Show all selected movies stacked
            Clear-Host
            Write-Host ''
            if ($SelectedMovies.Count -eq 1) { $selWord = 'movie' } else { $selWord = 'movies' }
            Write-Host "  $($C.Cyn)$($C.Bld)  SELECTED MOVIES$($C.Rst)  $($C.Dim)($($SelectedMovies.Count) $selWord)$($C.Rst)"

            # Sort selected movies in ascending order of list index
            $sortedGoList = [System.Collections.Generic.List[string]]::new()
            foreach ($entry in $DisplayEntries) {
                if ($SelectedMovies.Contains($entry.RelPath)) {
                    $sortedGoList.Add($entry.RelPath)
                }
            }
            foreach ($selRel in $SelectedMovies) {
                if (-not $sortedGoList.Contains($selRel)) {
                    $sortedGoList.Add($selRel)
                }
            }

            foreach ($selRel in $sortedGoList) {
                $details = $null
                if ($Cache.ContainsKey($selRel)) {
                    $details = $Cache[$selRel]
                } else {
                    Write-Host ''
                    $details = Resolve-TmdbMovie -FolderName $selRel
                    if ($details) {
                        $Cache[$selRel] = $details
                        Save-Cache -CacheData $Cache
                    }
                }
                if ($details) {
                    Show-MovieDetails -Details $details
                } else {
                    Write-Host ''
                    Write-Host "  $($C.Red)Could not retrieve info for: $selRel$($C.Rst)"
                    Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
                }
            }

            Write-Host ''
            Write-Host "  $($C.Cyn)[0]$($C.Rst) Back to list"
            Write-Host ''
            [void](Read-Host '  Press Enter to continue')

            $MultiSelectMode = $false
            $SelectedMovies.Clear()
            $NeedsRefresh = $true
            continue
        }

        # --- Toggle queued for all selected ---
        if ($inputTrimmed -ieq 'q' -or $inputTrimmed -ieq 'queue') {
            if ($SelectedMovies.Count -eq 0) {
                Write-Host ''
                Write-Host "$($C.Red)  No movies selected. Pick some numbers first.$($C.Rst)"
                $script:SuppressDelay = $true
                Start-Sleep -Milliseconds 1200
                continue
            }
            $qAdded = 0
            $qRemoved = 0
            foreach ($selRel in @($SelectedMovies)) {
                $qDetails = $null
                if ($Cache.ContainsKey($selRel)) { $qDetails = $Cache[$selRel] } else { $qDetails = Resolve-TmdbMovie -FolderName $selRel }
                if ($qDetails) {
                    $wasQueued = ($qDetails.queued -eq $true)
                    $qDetails | Add-Member -NotePropertyName 'queued' -NotePropertyValue (-not $wasQueued) -Force
                    $Cache[$selRel] = $qDetails
                    if ($wasQueued) { $qRemoved++ } else { $qAdded++ }
                }
            }
            Save-Cache -CacheData $Cache
            $NeedsRefresh = $true
            Write-Host ''
            Write-Host "  $($C.Grn)  Toggled queued: $qAdded added, $qRemoved removed.$($C.Rst)"
            $script:SuppressDelay = $true
            Start-Sleep -Milliseconds 1200
            continue
        }

        # --- Toggle watched for all selected ---
        if ($inputTrimmed -ieq 'w' -or $inputTrimmed -ieq 'watched') {
            if ($SelectedMovies.Count -eq 0) {
                Write-Host ''
                Write-Host "$($C.Red)  No movies selected. Pick some numbers first.$($C.Rst)"
                $script:SuppressDelay = $true
                Start-Sleep -Milliseconds 1200
                continue
            }
            $wAdded = 0
            $wRemoved = 0
            foreach ($selRel in @($SelectedMovies)) {
                $wDetails = $null
                if ($Cache.ContainsKey($selRel)) { $wDetails = $Cache[$selRel] } else { $wDetails = Resolve-TmdbMovie -FolderName $selRel }
                if ($wDetails) {
                    $wasWatched = ($wDetails.watched -eq $true)
                    $wDetails | Add-Member -NotePropertyName 'watched' -NotePropertyValue (-not $wasWatched) -Force
                    $Cache[$selRel] = $wDetails
                    if ($wasWatched) { $wRemoved++ } else { $wAdded++ }
                }
            }
            Save-Cache -CacheData $Cache
            $NeedsRefresh = $true
            Write-Host ''
            Write-Host "  $($C.Grn)  Toggled watched: $wAdded added, $wRemoved removed.$($C.Rst)"
            $script:SuppressDelay = $true
            Start-Sleep -Milliseconds 1200
            continue
        }

        # --- Export selected ---
        if ($inputTrimmed -ieq 'e' -or $inputTrimmed -ieq 'export') {
            if ($SelectedMovies.Count -eq 0) {
                Write-Host ''
                Write-Host "$($C.Red)  No movies selected.$($C.Rst)"
                $script:SuppressDelay = $true
                Start-Sleep -Milliseconds 1200
                continue
            }
            # Build a list of entries for just the selected movies
            $selEntries = [System.Collections.Generic.List[PSCustomObject]]::new()
            foreach ($entry in $DisplayEntries) {
                if ($SelectedMovies.Contains($entry.RelPath)) {
                    $selEntries.Add($entry)
                }
            }
            Start-BatchExport -EntriesToExport $selEntries -CacheData $Cache -ExportMode 'cache-and-md'
            $MultiSelectMode = $false
            $SelectedMovies.Clear()
            $NeedsRefresh = $true
            continue
        }
    }

    # ========== RANGE / MULTI-NUMBER SELECTION (e.g. 2-8, 1,3-5,9) ==========
    if ($inputTrimmed -match '[,\-]') {
        if (-not $MultiSelectMode) {
            Write-Host ''
            Write-Host "$($C.Red)  Range selection is only available in multi-select mode. Press M first.$($C.Rst)"
            $script:SuppressDelay = $true
            Start-Sleep -Milliseconds 1400
            continue
        }
        if ($dispTotal -eq 0) {
            Write-Host ''
            Write-Host "$($C.Red)  No movies in the current view to select.$($C.Rst)"
            $script:SuppressDelay = $true
            Start-Sleep -Milliseconds 1200
            continue
        }
        $rangeNums = [System.Collections.Generic.HashSet[int]]::new()
        $rangeError = $null
        $rangeParts = @($inputTrimmed -split ',' | ForEach-Object { $_.Trim() })
        foreach ($rPart in $rangeParts) {
            if ($rangeError) { break }
            if ([string]::IsNullOrWhiteSpace($rPart)) { $rangeError = "Empty entry. Use numbers and ranges like 1,3-5,9. Valid numbers: 1-$dispTotal."; break }
            if ($rPart -match '^-' -or $rPart -match '-$') { $rangeError = "Open-ended ranges are not allowed ('$rPart'). Use a start and end like 2-8."; break }
            if ($rPart -match '-') {
                $rBounds = $rPart -split '-'
                if ($rBounds.Count -ne 2) { $rangeError = "Invalid range format ('$rPart'). Use numbers and ranges like 1,3-5,9."; break }
                $rStart = 0; $rEnd = 0
                $p1 = [int]::TryParse($rBounds[0], [ref]$rStart)
                $p2 = [int]::TryParse($rBounds[1], [ref]$rEnd)
                if (-not $p1 -or -not $p2) { $rangeError = "Invalid range format ('$rPart'). Use numbers and ranges like 1,3-5,9."; break }
                if ($rStart -gt $rEnd) { $rangeError = "Reversed range '$rPart'. Use the smaller number first, e.g. $rEnd-$rStart."; break }
                if ($rStart -lt 1 -or $rEnd -gt $dispTotal) { $rangeError = "Range '$rPart' is out of bounds. Valid numbers: 1-$dispTotal."; break }
                for ($rn = $rStart; $rn -le $rEnd; $rn++) { [void]$rangeNums.Add($rn) }
                continue
            }
            $sn = 0
            if ([int]::TryParse($rPart, [ref]$sn)) {
                if ($sn -lt 1 -or $sn -gt $dispTotal) { $rangeError = "Number '$rPart' is out of bounds. Valid numbers: 1-$dispTotal."; break }
                [void]$rangeNums.Add($sn)
                continue
            }
            $rangeError = "Invalid token '$rPart'. Use numbers and ranges like 1,3-5,9. Valid numbers: 1-$dispTotal."
            break
        }

        if ($rangeError) {
            Write-Host ''
            Write-Host "$($C.Red)  $rangeError$($C.Rst)"
            $script:SuppressDelay = $true
            Start-Sleep -Milliseconds 1400
            continue
        }

        foreach ($rn in $rangeNums) {
            $rRel = $DisplayEntries[$rn - 1].RelPath
            if ($SelectedMovies.Contains($rRel)) {
                [void]$SelectedMovies.Remove($rRel)
            } else {
                [void]$SelectedMovies.Add($rRel)
            }
        }
        $NeedsRefresh = $true
        continue
    }
    $selNum = 0
    if ([int]::TryParse($inputTrimmed, [ref]$selNum)) {
        if ($selNum -lt 1 -or $selNum -gt $dispTotal) {
            Write-Host ''
            Write-Host "$($C.Red)  Invalid number. Enter 1-$dispTotal.$($C.Rst)"
            $script:SuppressDelay = $true
            Start-Sleep -Milliseconds 1200
            continue
        }

        $selIdx   = $selNum - 1
        $selEntry = $DisplayEntries[$selIdx]
        $selRel   = $selEntry.RelPath

        # --- Multi-select: toggle ---
        if ($MultiSelectMode) {
            if ($SelectedMovies.Contains($selRel)) {
                [void]$SelectedMovies.Remove($selRel)
            } else {
                [void]$SelectedMovies.Add($selRel)
            }
            continue
        }

        # --- Single select: movie detail view ---
        while ($true) {
            Clear-Host
            Write-Host ''
            Write-Host "  $($C.Cyn)$($C.Bld)  MOVIE INFO BROWSER$($C.Rst)  $($C.Dim)>  $selRel$($C.Rst)"
            Write-Host "  $($C.Prp)══════════════════════════════════════════════════════════$($C.Rst)"

            $details = $null
            $fromCache = $false

            if ($Cache.ContainsKey($selRel)) {
                $details = $Cache[$selRel]
                $fromCache = $true
                Write-Host "$($C.Dim)  (Loaded from cache)$($C.Rst)"
            }

            if (-not $details) {
                $details = Resolve-TmdbMovie -FolderName $selRel
                if ($details) {
                    $Cache[$selRel] = $details
                    Save-Cache -CacheData $Cache
                } else {
                    # Resolution failed or user cancelled, break immediately back to list
                    $CurrentPage = [Math]::Ceiling($selNum / $PageSize)
                    $NeedsRefresh = $true
                    break
                }
            }

            if ($details) {
                Show-MovieDetails -Details $details
            } else {
                Write-Host ''
                Write-Host "  $($C.Red)Could not retrieve movie info.$($C.Rst)"
                Write-Host ''
            }

            # Detail view controls
            if ($details -and $details.watched -eq $true) { $watchLabel = "Un$($C.Cyn)[W]$($C.Rst)atch" } else { $watchLabel = "$($C.Cyn)[W]$($C.Rst)atched" }
            if ($details -and $details.queued -eq $true) { $queueLabel = "De$($C.Cyn)[Q]$($C.Rst)ueue" } else { $queueLabel = "$($C.Cyn)[Q]$($C.Rst)ueue" }

            Write-Host "  $($C.Cyn)[Re]$($C.Rst)fresh  |  $watchLabel  |  $queueLabel  |  $($C.Cyn)[S]$($C.Rst)imilar  |  $($C.Cyn)[Po]$($C.Rst)ster  |  $($C.Cyn)[Ra]$($C.Rst)nd  |  $($C.Cyn)[P]$($C.Rst)lay  |  $($C.Cyn)[?]$($C.Rst) Help  |  $($C.Cyn)[0]$($C.Rst) Back"
            Write-Host ''
            $detailInput = Read-Host '  Enter choice'
            if ($null -eq $detailInput) { break }
            $detailTrimmed = $detailInput.Trim()

            # --- Help ---
            if ($detailTrimmed -ieq '?' -or $detailTrimmed -ieq 'h' -or $detailTrimmed -ieq 'help') {
                Show-HelpScreen -MenuName 'Details'
                continue
            }

            # --- Drag & drop import ---
            $detailDrop = Get-DroppedJsonPath $detailTrimmed
            if ($detailDrop) {
                Show-ListImportMenu -FilePath $detailDrop -CacheData $Cache -AllEntries $Entries
                continue
            }

            # --- Refresh ---
            if ($detailTrimmed -ieq 're' -or $detailTrimmed -ieq 'refresh') {
                $prevWatched = ($details -and $details.watched -eq $true)
                $prevQueued  = ($details -and $details.queued -eq $true)
                if ($Cache.ContainsKey($selRel)) { $Cache.Remove($selRel) }
                Write-Host ''
                $details = Resolve-TmdbMovie -FolderName $selRel -ForceRefresh
                if ($details) {
                    if ($prevWatched) { $details | Add-Member -NotePropertyName 'watched' -NotePropertyValue $true -Force }
                    if ($prevQueued)  { $details | Add-Member -NotePropertyName 'queued'  -NotePropertyValue $true -Force }
                    $Cache[$selRel] = $details
                    Save-Cache -CacheData $Cache
                }
                continue
            }

            # --- Watch toggle ---
            if ($detailTrimmed -ieq 'w' -or $detailTrimmed -ieq 'watch' -or $detailTrimmed -ieq 'watched') {
                if ($details) {
                    $currentWatched = $details.watched -eq $true
                    $details | Add-Member -NotePropertyName 'watched' -NotePropertyValue (-not $currentWatched) -Force
                    $Cache[$selRel] = $details
                    Save-Cache -CacheData $Cache
                    if (-not $currentWatched) { $statusMsg = 'Marked as watched' } else { $statusMsg = 'Marked as unwatched' }
                    Write-Host "  $($C.Grn)  $statusMsg$($C.Rst)"
                    Start-Sleep -Milliseconds 600
                }
                continue
            }

            # --- Queue toggle ---
            if ($detailTrimmed -ieq 'q' -or $detailTrimmed -ieq 'queue') {
                if ($details) {
                    $currentQueued = $details.queued -eq $true
                    $details | Add-Member -NotePropertyName 'queued' -NotePropertyValue (-not $currentQueued) -Force
                    $Cache[$selRel] = $details
                    Save-Cache -CacheData $Cache
                    if (-not $currentQueued) { $statusMsg = 'Added to queue' } else { $statusMsg = 'Removed from queue' }
                    Write-Host "  $($C.Grn)  $statusMsg$($C.Rst)"
                    Start-Sleep -Milliseconds 600
                }
                continue
            }

            # --- Random pick ---
            if ($detailTrimmed -ieq 'ra' -or $detailTrimmed -ieq 'rand' -or $detailTrimmed -ieq 'random') {
                if ($dispTotal -gt 0) {
                    $randIdx = Get-Random -Minimum 0 -Maximum $dispTotal
                    $selEntry = $DisplayEntries[$randIdx]
                    $selRel = $selEntry.RelPath
                    $selNum = $randIdx + 1
                    # Clear cached details so the loop re-fetches for the new movie
                    $details = $null
                    if ($Cache.ContainsKey($selRel)) {
                        $details = $Cache[$selRel]
                    }
                }
                continue
            }

            # --- Play movie ---
            if ($detailTrimmed -ieq 'p' -or $detailTrimmed -ieq 'play') {
                $movieFolder = Join-Path $RootPrefix $selRel
                $videoExtensions = @('*.mkv', '*.mp4', '*.avi', '*.m4v', '*.wmv', '*.mov', '*.flv', '*.webm')
                $videoFiles = @()
                foreach ($ext in $videoExtensions) {
                    $videoFiles += @(Get-ChildItem -LiteralPath $movieFolder -Filter $ext -File -ErrorAction SilentlyContinue)
                }
                $targetVideoFile = $null
                if ($videoFiles.Count -eq 0) {
                    Write-Host "  $($C.Red)  No video files found in this folder.$($C.Rst)"
                    Start-Sleep -Milliseconds 1200
                } elseif ($videoFiles.Count -eq 1) {
                    $targetVideoFile = $videoFiles[0]
                    Write-Host "  $($C.Grn)  Playing: $($targetVideoFile.Name)$($C.Rst)"
                    Start-Process $targetVideoFile.FullName
                    Start-Sleep -Milliseconds 800
                } else {
                    Write-Host ''
                    Write-Host "  $($C.Cyn)Multiple video files found:$($C.Rst)"
                    $sortedVideos = $videoFiles | Sort-Object Length -Descending
                    for ($vi = 0; $vi -lt $sortedVideos.Count; $vi++) {
                        $vf = $sortedVideos[$vi]
                        $sizeMB = [Math]::Round($vf.Length / 1MB, 1)
                        Write-Host "  $($C.Cyn)$($vi + 1)$($C.Rst) - $($C.Wht)$($vf.Name)$($C.Rst) $($C.Dim)($sizeMB MB)$($C.Rst)"
                    }
                    Write-Host "  $($C.Cyn)0$($C.Rst) - Cancel"
                    Write-Host ''
                    $vPick = Read-Host '  Select file to play'
                    $vNum = 0
                    if ([int]::TryParse($vPick.Trim(), [ref]$vNum) -and $vNum -ge 1 -and $vNum -le $sortedVideos.Count) {
                        $targetVideoFile = $sortedVideos[$vNum - 1]
                        Write-Host "  $($C.Grn)  Playing: $($targetVideoFile.Name)$($C.Rst)"
                        Start-Process $targetVideoFile.FullName
                        Start-Sleep -Milliseconds 800
                    }
                }

                if ($targetVideoFile) {
                    while ($true) {
                        Write-Host ''
                        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
                        Write-Host "  $($C.Cyn)$($C.Bld)  POST-PLAY OPTIONS$($C.Rst)"
                        Write-Host "  $($C.Prp)──────────────────────────────────────────────────────────$($C.Rst)"
                        $postActions = @()
                        $postActions += "$($C.Cyn)[W]$($C.Rst) Mark as watched"
                        $postActions += "$($C.Cyn)[D]$($C.Rst) Dequeue"
                        $postActions += "$($C.Cyn)[B]$($C.Rst) Both (watch + dequeue)"
                        $postActions += "$($C.Cyn)[P]$($C.Rst) Play again"
                        $postActions += "$($C.Cyn)[0]$($C.Rst) Back to details"
                        Write-Host "  $($postActions -join '  |  ')"
                        Write-Host ''
                        $postInput = Read-Host '  Enter choice'
                        if ($null -eq $postInput) { break }
                        $postTrimmed = $postInput.Trim()

                        if ($postTrimmed -eq '0') { break }
                        if ($postTrimmed -ieq 'w') {
                            if ($details) {
                                $details | Add-Member -NotePropertyName 'watched' -NotePropertyValue $true -Force
                                $Cache[$selRel] = $details
                                Save-Cache -CacheData $Cache
                                Write-Host "  $($C.Grn)  Marked as watched.$($C.Rst)"
                                Start-Sleep -Milliseconds 600
                            }
                            continue
                        }
                        if ($postTrimmed -ieq 'd') {
                            if ($details) {
                                $details | Add-Member -NotePropertyName 'queued' -NotePropertyValue $false -Force
                                $Cache[$selRel] = $details
                                Save-Cache -CacheData $Cache
                                Write-Host "  $($C.Grn)  Removed from queue.$($C.Rst)"
                                Start-Sleep -Milliseconds 600
                            }
                            continue
                        }
                        if ($postTrimmed -ieq 'b') {
                            if ($details) {
                                $details | Add-Member -NotePropertyName 'watched' -NotePropertyValue $true -Force
                                $details | Add-Member -NotePropertyName 'queued' -NotePropertyValue $false -Force
                                $Cache[$selRel] = $details
                                Save-Cache -CacheData $Cache
                                Write-Host "  $($C.Grn)  Marked as watched and removed from queue.$($C.Rst)"
                                Start-Sleep -Milliseconds 600
                            }
                            continue
                        }
                        if ($postTrimmed -ieq 'p') {
                            Write-Host "  $($C.Grn)  Playing again: $($targetVideoFile.Name)$($C.Rst)"
                            Start-Process $targetVideoFile.FullName
                            Start-Sleep -Milliseconds 800
                            continue
                        }
                        Write-Host "  $($C.Red)Invalid option: `"$postTrimmed`".$($C.Rst)"
                        Start-Sleep -Milliseconds 600
                    }
                }
                continue
            }

            # --- Similar movies ---
            if ($detailTrimmed -ieq 's' -or $detailTrimmed -ieq 'sim' -or $detailTrimmed -ieq 'similar') {
                if ($details) {
                    Show-SimilarMovies -Details $details -AllEntries $Entries -CacheData $Cache
                }
                continue
            }

            # --- Poster ---
            if ($detailTrimmed -ieq 'po' -or $detailTrimmed -ieq 'poster') {
                if ($details -and $details.poster_path) {
                    $imageBaseUrl = 'https://image.tmdb.org/t/p/w500'
                    $fullPosterUrl = "$imageBaseUrl$($details.poster_path)"
                    $posterTitle = if ($details.title) { $details.title } else { 'Unknown' }
                    Show-MoviePoster -PosterUrl $fullPosterUrl -MovieTitle $posterTitle
                } else {
                    Write-Host "  $($C.Dim)  No poster available for this movie.$($C.Rst)"
                    Start-Sleep -Milliseconds 1200
                }
                continue
            }

            # --- Back ---
            if ($detailTrimmed -eq '0') {
                $CurrentPage = [Math]::Ceiling($selNum / $PageSize)
                $NeedsRefresh = $true
                break
            }

            Write-Host "$($C.Red)  Invalid input.$($C.Rst)"
            Start-Sleep -Milliseconds 600
        }
    } else {
        if ([string]::IsNullOrWhiteSpace($inputTrimmed)) {
            # Empty input - silently re-render the current page (page/filter/sort state unchanged)
            $NeedsRefresh = $true
        } else {
            Write-Host ''
            Write-Host "$($C.Red)  Unknown command: `"$inputTrimmed`". Press ? for help.$($C.Rst)"
            $script:SuppressDelay = $true
            Start-Sleep -Milliseconds 1200
        }
    }
    } catch {
        Clear-Host
        Write-Host ''
        Write-Host "  $($C.Red)============================================================$($C.Rst)"
        Write-Host "  $($C.Red)$($C.Bld)  ERROR OCCURRED$($C.Rst)"
        Write-Host "  $($C.Red)============================================================$($C.Rst)"
        Write-Host ''
        Write-Host "  $($C.Wht)An unexpected error occurred while executing the command.$($C.Rst)"
        Write-Host "  $($C.Cyn)Details:$($C.Rst) $_"
        Write-Host ''
        Write-Host "  $($C.Red)============================================================$($C.Rst)"
        Write-Host ''
        [void](Read-Host '  Press Enter to continue')
        $NeedsRefresh = $true
    }
}
