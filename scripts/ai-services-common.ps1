# Shared by start-ai-services.ps1 and ai-services-panel.ps1 (dot-sourced).

# Health URL per service. "Up" = answers HTTP at all.
$AiServices = [ordered]@{
    "instantmesh"        = "http://127.0.0.1:43839/api/health"
    "fooocus-api"        = "http://127.0.0.1:8888/"
    "fooocus-ui"         = "http://127.0.0.1:7865/"
    "instantmesh-proxy"  = "http://127.0.0.1:8787/health"
    "ollama"             = "http://127.0.0.1:11434/api/version"
}

# "Up" = answers HTTP at all (any status, incl. 401/404). A listening socket alone isn't
# enough - a paused or wedged process still accepts connections but never replies.
function Test-Up($url, $timeoutSec = 5) {
    try { Invoke-WebRequest -UseBasicParsing -TimeoutSec $timeoutSec $url | Out-Null; return $true }
    catch { return [bool]$_.Exception.Response }
}

# Where to open things from, as text lines. ZeroTier = reachable from any device on the
# ZeroTier network, wherever it is; LAN = same campus network only.
function Get-ServingDetails {
    $ips = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' -and
                       $_.InterfaceAlias -notlike 'vEthernet*' })
    $endpoints = [ordered]@{ "InstantMesh UI" = 43839; "Fooocus UI" = 7865; "Fooocus-API docs" = 8888; "Ollama API" = 11434 }
    $lines = @("Network access:")
    foreach ($ip in @(@{ IPAddress = '127.0.0.1'; InterfaceAlias = 'this PC only' }) + $ips) {
        $kind = if ($ip.InterfaceAlias -like 'ZeroTier*') { 'global (ZeroTier)' }
                elseif ($ip.IPAddress -eq '127.0.0.1') { 'local' } else { 'LAN' }
        $lines += ("  {0,-17} {1}  [{2}]" -f $kind, $ip.IPAddress, $ip.InterfaceAlias)
        foreach ($e in $endpoints.Keys) {
            $path = switch ($e) { 'Fooocus-API docs' { '/docs' } 'Ollama API' { '/api/tags' } default { '/' } }
            $lines += ("      {0,-17} http://{1}:{2}{3}" -f $e, $ip.IPAddress, $endpoints[$e], $path)
        }
    }
    $lines += ("  {0,-17} https://instantmesh.zpsyche.com  (Cloudflare Tunnel -> proxy :8787, API only, sign-in required)" -f 'public')
    return $lines
}
