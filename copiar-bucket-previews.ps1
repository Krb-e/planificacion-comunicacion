# ============================================================================
#  Copia el bucket "previews" del proyecto viejo al nuevo.
#
#  Origen:  kcimrkqafrwoftoatwgl  (bucket publico, se baja sin credenciales)
#  Destino: asxxonwmtwdyutfwnzjd  (sube con la service_role key)
#
#  COMO USARLO (Windows PowerShell):
#    1. Conseguir la service_role key del proyecto NUEVO:
#       https://supabase.com/dashboard/project/asxxonwmtwdyutfwnzjd/settings/api-keys
#       Es la que dice "service_role" / "secret". Empieza con sb_secret_ o eyJ...
#    2. Abrir PowerShell (tecla Windows -> escribir "powershell" -> Enter)
#    3. Pegar estas dos lineas, con la key real:
#         $env:SB_KEY = "la_service_role_key"
#         powershell -ExecutionPolicy Bypass -File "C:\ruta\copiar-bucket-previews.ps1"
#
#  Se puede cortar con Ctrl+C y volver a correr: saltea lo que ya subio.
# ============================================================================

$ErrorActionPreference = "Stop"

$REF_VIEJO = "kcimrkqafrwoftoatwgl"
$REF_NUEVO = "asxxonwmtwdyutfwnzjd"
$BUCKET    = "previews"

$KEY = $env:SB_KEY
if ([string]::IsNullOrWhiteSpace($KEY)) {
    Write-Host "ERROR: falta la service_role key." -ForegroundColor Red
    Write-Host 'Antes de correr el script, ejecuta:  $env:SB_KEY = "tu_service_role_key"'
    exit 1
}

$hdr = @{ apikey = $KEY; Authorization = "Bearer $KEY" }

# ---- 1. Traer la lista de archivos desde la base nueva ---------------------
Write-Host "Pidiendo la lista de previews a la base..." -ForegroundColor Cyan

$urls = New-Object System.Collections.Generic.List[string]
$desde = 0
while ($true) {
    $r = Invoke-RestMethod -Method Get `
        -Uri "https://$REF_NUEVO.supabase.co/rest/v1/pieces?select=preview_url&preview_url=neq.&limit=1000&offset=$desde" `
        -Headers $hdr
    if (-not $r -or $r.Count -eq 0) { break }
    foreach ($f in $r) { if ($f.preview_url) { $urls.Add($f.preview_url) } }
    if ($r.Count -lt 1000) { break }
    $desde += 1000
}

# Quedarse con la ruta dentro del bucket, sin repetidos
$rutas = $urls |
    Where-Object { $_ -match "/object/public/$BUCKET/(.+)$" } |
    ForEach-Object { if ($_ -match "/object/public/$BUCKET/(.+)$") { $Matches[1] } } |
    Select-Object -Unique

Write-Host ("Archivos a copiar: {0}" -f $rutas.Count) -ForegroundColor Cyan
Write-Host ""

# ---- 2. Copiar uno por uno ------------------------------------------------
$ok = 0; $salteados = 0; $fallos = 0; $i = 0
$tmp = Join-Path $env:TEMP "previews_copia.bin"
$inicio = Get-Date

foreach ($ruta in $rutas) {
    $i++
    $rutaUrl = ($ruta -split '/' | ForEach-Object { [uri]::EscapeDataString($_) }) -join '/'
    $origen  = "https://$REF_VIEJO.supabase.co/storage/v1/object/public/$BUCKET/$rutaUrl"
    $destino = "https://$REF_NUEVO.supabase.co/storage/v1/object/$BUCKET/$rutaUrl"

    # Ya esta en el destino?
    try {
        Invoke-WebRequest -Method Head -Uri "https://$REF_NUEVO.supabase.co/storage/v1/object/public/$BUCKET/$rutaUrl" `
            -UseBasicParsing -TimeoutSec 30 | Out-Null
        $salteados++
        if ($i % 50 -eq 0) { Write-Host "[$i/$($rutas.Count)] ok:$ok salteados:$salteados fallos:$fallos" }
        continue
    } catch { }

    try {
        Invoke-WebRequest -Uri $origen -OutFile $tmp -UseBasicParsing -TimeoutSec 120

        $tipo = switch -Regex ([System.IO.Path]::GetExtension($ruta).ToLower()) {
            '\.(jpg|jpeg)$' { 'image/jpeg' }
            '\.png$'        { 'image/png' }
            '\.webp$'       { 'image/webp' }
            '\.gif$'        { 'image/gif' }
            '\.mp4$'        { 'video/mp4' }
            '\.mov$'        { 'video/quicktime' }
            '\.webm$'       { 'video/webm' }
            default         { 'application/octet-stream' }
        }

        $h2 = @{ apikey = $KEY; Authorization = "Bearer $KEY"; "x-upsert" = "true"; "cache-control" = "31536000" }
        Invoke-WebRequest -Method Post -Uri $destino -Headers $h2 `
            -ContentType $tipo -InFile $tmp -UseBasicParsing -TimeoutSec 180 | Out-Null
        $ok++
    } catch {
        $fallos++
        Write-Host ("  FALLO {0} : {1}" -f $ruta, $_.Exception.Message) -ForegroundColor DarkYellow
    }

    if ($i % 25 -eq 0) {
        $min = ((Get-Date) - $inicio).TotalMinutes
        Write-Host ("[{0}/{1}] copiados:{2} salteados:{3} fallos:{4}  ({5:N1} min)" -f `
            $i, $rutas.Count, $ok, $salteados, $fallos, $min)
    }
}

Remove-Item $tmp -ErrorAction SilentlyContinue

Write-Host ""
Write-Host "=== TERMINADO ===" -ForegroundColor Green
Write-Host ("  copiados:  {0}" -f $ok)
Write-Host ("  ya estaban:{0}" -f $salteados)
Write-Host ("  fallos:    {0}" -f $fallos)
Write-Host ""
Write-Host "Si hubo fallos, volve a correr el script: saltea lo ya subido."
