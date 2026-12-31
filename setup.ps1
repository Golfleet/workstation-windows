# =====================================================================
# Script de Padronizacao de Estacao de Trabalho Windows (Golfleet)
# Etapa 1: Validacoes + Hostname + Reboot | Etapa 2: Padronizacao
# =====================================================================
param(
    [int]$Etapa = 1
)

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'

$PastaRepo          = "C:\workstation-windows"
$StateFile          = Join-Path $PastaRepo "state.xml"
$TaskName           = "GolfleetWorkstationEtapa2"
$TempDir            = Join-Path $env:TEMP "workstation-tmp"
$Erros              = New-Object System.Collections.Generic.List[string]
$LogIniciado        = $false
$LogFile            = Join-Path $env:USERPROFILE "workstation.log"
$HostnameAtual      = [System.Net.Dns]::GetHostName()
$script:TotalEtapas = 11
$script:EtapaAtual  = 0

function Write-Log {
    param(
        [string]$Mensagem,
        [ConsoleColor]$Cor = [ConsoleColor]::Gray
    )
    Write-Host $Mensagem -ForegroundColor $Cor
    if ($LogIniciado) {
        Add-Content -Path $LogFile -Value $Mensagem -Encoding UTF8 -ErrorAction SilentlyContinue
    }
}

function Invoke-Step {
    param(
        [string]$Nome,
        [scriptblock]$Acao,
        [switch]$SemProgresso
    )
    $strTempo = if ($DataInicio) {
        $dec = (Get-Date) - $DataInicio
        "{0:00}m {1:00}s" -f [int]$dec.TotalMinutes, $dec.Seconds
    } else {
        "00m 00s"
    }

    if ($SemProgresso) {
        $prefixo = "[$strTempo]"
        try { $Host.UI.RawUI.WindowTitle = "Padronizacao Golfleet ($strTempo) | $Nome" } catch {}
    } else {
        $script:EtapaAtual++
        $pct     = [math]::Min(100, [math]::Round(($script:EtapaAtual / $script:TotalEtapas) * 100))
        $prefixo = "[$strTempo | $pct%]"
        try { $Host.UI.RawUI.WindowTitle = "Padronizacao Golfleet - $pct% ($strTempo) | $Nome" } catch {}
    }

    Write-Log "$prefixo -> $Nome..." Cyan
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        & $Acao
        $sw.Stop()
        Write-Log "   [OK] $Nome ($([int]$sw.Elapsed.TotalSeconds)s)" Green
    } catch {
        $sw.Stop()
        $msgErro = "[ERRO] $Nome`: $($_.Exception.Message)"
        $Erros.Add($msgErro)
        Write-Log "   $msgErro ($([int]$sw.Elapsed.TotalSeconds)s)" Red
    }
}

function Get-RepoHeaders {
    param(
        [string]$User,
        [System.Security.SecureString]$SecurePass
    )
    $BSTR  = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecurePass)
    $plain = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($BSTR)
    [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($BSTR)
    $b64   = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("${User}:${plain}"))
    $plain = $null
    return @{
        "Authorization" = "Basic $b64"
        "User-Agent"    = "ansible-httpget"
    }
}

Write-Host "=======================================================" -ForegroundColor Cyan
Write-Host "     PADRONIZACAO ESTACAO DE TRABALHO WINDOWS          " -ForegroundColor Cyan
Write-Host "=======================================================" -ForegroundColor Cyan

# =====================================================================
# [1/6] Validacao de Privilegios (Administrador)
# =====================================================================
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $IsAdmin) {
    Write-Warning "ERRO: Execute o PowerShell como Administrador!"
    exit 1
}

if ($Etapa -eq 1) {
    $DataInicio = Get-Date
    Write-Host "`n[1/6] Validando permissao de Administrador..." -ForegroundColor Cyan
    Write-Host "OK: PowerShell em execucao com privilegios de Administrador." -ForegroundColor Green

    # =====================================================================
    # [2/6] Coleta e Validacao de Parametros + Healthcheck do Repositorio
    # =====================================================================
    Write-Host "`n[2/6] Coletando e validando parametros do ambiente..." -ForegroundColor Cyan

    while ($true) {
        $novoNome = Read-Host "Digite o NOVO NOME da maquina (Enter para manter '$HostnameAtual')"
        if ([string]::IsNullOrWhiteSpace($novoNome)) {
            $novoNome = $HostnameAtual
            Write-Host "OK: Mantendo hostname atual '$novoNome'." -ForegroundColor Green
            break
        }
        if ($novoNome.Length -gt 15 -or $novoNome -notmatch '^[a-zA-Z0-9-]+$') {
            Write-Host "ERRO: O nome deve ter ate 15 caracteres (apenas letras, numeros e hifen)." -ForegroundColor Red
        } else {
            Write-Host "OK: Hostname '$novoNome' validado." -ForegroundColor Green
            break
        }
    }

    while ($true) {
        $SenhaAdmin = Read-Host "Digite a SENHA para a conta de Administrador local" -AsSecureString
        if ($SenhaAdmin.Length -gt 0) { break }
        Write-Host "ERRO: A senha de Administrador nao pode ficar em branco." -ForegroundColor Red
    }

    $RepoMsg = ""
    while ($true) {
        $RepoHost = ""
        while ([string]::IsNullOrWhiteSpace($RepoHost)) {
            $RepoHost = Read-Host "Digite a repo_url"
            if ([string]::IsNullOrWhiteSpace($RepoHost)) {
                Write-Host "ERRO: Este campo e obrigatorio." -ForegroundColor Red
            }
        }
        $RepoHost = $RepoHost -replace '^https?://', '' -replace '/+$', ''

        $RepoUser = ""
        while ([string]::IsNullOrWhiteSpace($RepoUser)) {
            $RepoUser = Read-Host "Digite o repo_user"
            if ([string]::IsNullOrWhiteSpace($RepoUser)) {
                Write-Host "ERRO: Este campo e obrigatorio." -ForegroundColor Red
            }
        }

        $RepoPass = $null
        while ($null -eq $RepoPass -or $RepoPass.Length -eq 0) {
            $RepoPass = Read-Host "Digite a repo_pass" -AsSecureString
            if ($RepoPass.Length -eq 0) {
                Write-Host "ERRO: A senha do repositorio nao pode ficar em branco." -ForegroundColor Red
            }
        }

        $RepoUrl     = "https://$RepoHost"
        $RepoHeaders = Get-RepoHeaders -User $RepoUser -SecurePass $RepoPass

        Write-Host "Validando acesso em $RepoUrl/healtcheck.html ..." -ForegroundColor DarkGray
        try {
            $resp = Invoke-WebRequest -Uri "$RepoUrl/healtcheck.html" -Headers $RepoHeaders -TimeoutSec 10 -UseBasicParsing -ErrorAction Stop
            $body = ($resp.Content | Out-String).Trim()
            if ($body -match '(?i)\b(up|ok)\b') {
                $RepoMsg = "OK: Repositorio validado com sucesso ($RepoUrl/healtcheck.html)."
                Write-Host $RepoMsg -ForegroundColor Green
                break
            } else {
                Write-Host "ERRO: healtcheck.html respondeu HTTP 200, mas sem 'up' ou 'ok' (recebido: '$body'). Tente novamente." -ForegroundColor Red
            }
        } catch {
            $statusCode = $null
            if ($_.Exception.Response -and $_.Exception.Response.StatusCode) {
                $statusCode = [int]$_.Exception.Response.StatusCode
            }
            switch ($statusCode) {
                401 { Write-Host "ERRO: Usuario ou senha do repositorio incorretos (HTTP 401). Tente novamente." -ForegroundColor Red }
                403 { Write-Host "ERRO: Acesso bloqueado pelo servidor/WAF em healtcheck.html (HTTP 403). Tente novamente." -ForegroundColor Red }
                404 { Write-Host "ERRO: Arquivo healtcheck.html nao encontrado em $RepoUrl/healtcheck.html (HTTP 404). Tente novamente." -ForegroundColor Red }
                default { Write-Host "ERRO: Falha ao conectar em $RepoUrl/healtcheck.html ($($_.Exception.Message)). Tente novamente." -ForegroundColor Red }
            }
        }
        Write-Host ""
    }

    if ($novoNome -ne $HostnameAtual) {
        $AcaoReboot = "Alterar para '$novoNome' -> REINICIAR automaticamente (Etapa 1/2)"
    } else {
        $AcaoReboot = "Ja esta como '$novoNome' -> SEM reinicio intermediario (execucao direta)"
    }

    # Resumo para confirmacao
    Write-Host "`n-------------------------------------------------------" -ForegroundColor Cyan
    Write-Host "RESUMO DAS CONFIGURACOES:" -ForegroundColor Cyan
    Write-Host "-------------------------------------------------------" -ForegroundColor Cyan
    Write-Host "Hostname Atual: $HostnameAtual"
    Write-Host "Novo Hostname:  $novoNome"
    Write-Host "Acao Hostname:  $AcaoReboot" -ForegroundColor Yellow
    Write-Host "Usuario Atual:  $env:USERNAME"
    Write-Host "URL Repo:       $RepoHost"
    Write-Host "User Repo:      $RepoUser"
    Write-Host "Password:       ********"
    Write-Host "Pasta excluida: $PastaRepo (ao final da Etapa 2)"
    Write-Host "Arquivo de Log: $LogFile"
    Write-Host "-------------------------------------------------------" -ForegroundColor Cyan

    $Confirm = Read-Host "Os dados acima estao corretos? (s/n)"
    if ($Confirm -notmatch '^[sS]$') {
        Write-Host "Operacao cancelada pelo usuario." -ForegroundColor Yellow
        exit 0
    }

    # Reinicia o cronometro a partir da confirmacao para medir a execucao real
    $DataInicio = Get-Date

    # Inicializacao do Log
    if (Test-Path $LogFile) { Remove-Item -Path $LogFile -Force -ErrorAction SilentlyContinue }
    $VersaoSO = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption
    $Cabecalho = @"
=======================================================
     PADRONIZACAO ESTACAO DE TRABALHO WINDOWS          
=======================================================
Inicio:        $($DataInicio.ToString('dd/MM/yyyy HH:mm:ss'))
Hostname Orig: $HostnameAtual
Novo Hostname: $novoNome
Acao Hostname: $AcaoReboot
Versao SO:     $VersaoSO
$RepoMsg
-------------------------------------------------------
"@
    Set-Content -Path $LogFile -Value $Cabecalho -Encoding UTF8
    $LogIniciado = $true

    # Verifica se ja existe um rename pendente no Registro
    $NomePendente = (Get-ItemProperty -Path "HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName" -Name "ComputerName" -ErrorAction SilentlyContinue).ComputerName

    if ($novoNome -ne $HostnameAtual) {
        Write-Log "`n[ETAPA 1/2] Alterando Hostname e preparando retomada automatica..." Cyan

        if ($NomePendente -eq $novoNome) {
            Write-Log "   [INFO] Rename para '$novoNome' ja estava pendente. Prosseguindo para o reboot..." DarkGray
        } else {
            Invoke-Step "Alterar Hostname para '$novoNome'" -SemProgresso {
                Rename-Computer -NewName $novoNome -Force -ErrorAction Stop | Out-Null
            }
        }

        if ($Erros.Count -gt 0) {
            Write-Log "ERRO ao alterar hostname. Abortando reinicializacao." Red
            exit 1
        }

        # Salva estado com senhas criptografadas via DPAPI do usuario atual
        $Estado = [PSCustomObject]@{
            DataInicio = $DataInicio
            NovoNome   = $novoNome
            SenhaAdmin = $SenhaAdmin
            RepoHost   = $RepoHost
            RepoUser   = $RepoUser
            RepoPass   = $RepoPass
            LogFile    = $LogFile
        }
        $Estado | Export-Clixml -Path $StateFile -Force

        # Registra tarefa agendada usando o SID do usuario (nao quebra apos Rename-Computer)
        Invoke-Step "Registrar tarefa de retomada automatica ($TaskName)" -SemProgresso {
            $UserSid    = ([System.Security.Principal.WindowsIdentity]::GetCurrent()).User.Value
            $ScriptPath = Join-Path $PastaRepo "setup.ps1"
            $Action     = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoExit -NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`" -Etapa 2"
            $Trigger    = New-ScheduledTaskTrigger -AtLogOn
            $Principal  = New-ScheduledTaskPrincipal -UserId $UserSid -LogonType Interactive -RunLevel Highest
            $Settings   = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries

            Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
            Register-ScheduledTask -TaskName $TaskName -Action $Action -Trigger $Trigger -Principal $Principal -Settings $Settings -Force -ErrorAction Stop | Out-Null
        }

        if ($Erros.Count -gt 0) {
            Write-Log "ERRO ao registrar tarefa agendada. Abortando reinicializacao." Red
            exit 1
        }

        Write-Log "`nReiniciando em 5 segundos para aplicar o hostname '$novoNome'..." Yellow
        Write-Log "Apos o login no Windows, a Etapa 2 abrira automaticamente." Yellow
        shutdown.exe /r /t 5 /f /c "Reiniciando para aplicar o novo Hostname e continuar a padronizacao Golfleet"
        exit 0
    } else {
        Write-Log "`n[AVISO] O hostname '$novoNome' ja e o nome ativo desta maquina." Yellow
        Write-Log "[AVISO] Nenhuma reinicializacao e necessaria agora - seguindo direto para a padronizacao..." Yellow
        Start-Sleep -Seconds 3
    }
}

# =====================================================================
# ETAPA 2: Retomada apos Reboot (ou continuacao direta se hostname igual)
# =====================================================================
if ($Etapa -eq 2) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue

    if (-not (Test-Path $StateFile)) {
        Write-Warning "ERRO: Arquivo de estado ($StateFile) nao encontrado. Execute a Etapa 1 novamente."
        Read-Host "Pressione Enter para fechar"
        exit 1
    }

    $Estado      = Import-Clixml -Path $StateFile
    $DataInicio  = $Estado.DataInicio
    $novoNome    = $Estado.NovoNome
    $SenhaAdmin  = $Estado.SenhaAdmin
    $RepoHost    = $Estado.RepoHost
    $RepoUser    = $Estado.RepoUser
    $RepoPass    = $Estado.RepoPass
    $LogFile     = $Estado.LogFile
    $RepoUrl     = "https://$RepoHost"
    $RepoHeaders = Get-RepoHeaders -User $RepoUser -SecurePass $RepoPass
    $LogIniciado = $true

    Remove-Item -Path $StateFile -Force -ErrorAction SilentlyContinue

    Write-Log "`n[ETAPA 2/2] Retomando padronizacao automaticamente apos reinicializacao..." Cyan
    Write-Log "   [OK] Hostname ativo confirmado: $HostnameAtual" Green
}

# =====================================================================
# [3/6] Exclusoes Defender, Wallpaper, Energia e Admin
# =====================================================================
Write-Log "`n[3/6] Aplicando configuracoes do sistema e Windows Defender..." Cyan

Invoke-Step "Adicionar exclusoes no Windows Defender (Mesh Agent e Zabbix Agent 2)" {
    New-Item -ItemType Directory -Force -Path $TempDir | Out-Null
    New-Item -ItemType Directory -Force -Path "C:\Program Files\Zabbix Agent 2" | Out-Null
    New-Item -ItemType Directory -Force -Path "C:\Program Files\Mesh Agent" | Out-Null
    Add-MpPreference -ExclusionPath "C:\Program Files\Mesh Agent", "C:\Program Files\Zabbix Agent 2", $TempDir -ErrorAction Stop
}

Invoke-Step "Configurar Wallpaper e plano de energia (5 min)" {
    $urlWallpaper     = "https://golfleet.com.br/wallpaper/golfleet1.png"
    $caminhoWallpaper = Join-Path $env:USERPROFILE "Pictures\golfleet_wallpaper.png"
    Invoke-WebRequest -Uri $urlWallpaper -OutFile $caminhoWallpaper -UseBasicParsing -ErrorAction Stop

    # Define ajuste como Preencher (Fill) sem lado a lado
    Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name WallpaperStyle -Value 10
    Set-ItemProperty -Path "HKCU:\Control Panel\Desktop" -Name TileWallpaper -Value 0

    if (-not ([System.Management.Automation.PSTypeName]'WallpaperHelper').Type) {
        Add-Type -TypeDefinition @"
using System.Runtime.InteropServices;
public class WallpaperHelper {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
}
"@
    }

    # 0x0014 = SPI_SETDESKWALLPAPER | 0x03 = SPIF_UPDATEINIFILE | SPIF_SENDCHANGE
    $ok = [WallpaperHelper]::SystemParametersInfo(0x0014, 0, $caminhoWallpaper, 0x03)
    if (-not $ok) {
        throw "Falha ao aplicar wallpaper via SystemParametersInfo."
    }

    powercfg /change monitor-timeout-ac 5
    powercfg /change monitor-timeout-dc 5
    powercfg /change standby-timeout-ac 5
    powercfg /change standby-timeout-dc 5
}

Invoke-Step "Ativar e definir senha da conta Administrador local" {
    $ContaAdmin = Get-LocalUser -Name "Administrador" -ErrorAction SilentlyContinue
    if (-not $ContaAdmin) { $ContaAdmin = Get-LocalUser -Name "Administrator" -ErrorAction SilentlyContinue }
    if (-not $ContaAdmin) { throw "Conta Administrador/Administrator nao encontrada." }
    $ContaAdmin | Set-LocalUser -Password $SenhaAdmin -ErrorAction Stop
    $ContaAdmin | Enable-LocalUser -ErrorAction Stop
}

# =====================================================================
# [4/6] Instalacao de Aplicativos Basicos (Winget)
# =====================================================================
Write-Log "`n[4/6] Instalando aplicativos basicos via Winget..." Cyan

$apps = @("Google.Chrome", "Flameshot.Flameshot", "Adobe.Acrobat.Reader.64-bit", "Discord.Discord")
foreach ($app in $apps) {
    Invoke-Step "Instalar $app" {
        if ($app -eq "Discord.Discord") {
            # Mantem o UAC silencioso durante o winget E durante o pos-instalacao (Discord System Helper)
            $uacPath      = "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System"
            $uacProps     = Get-ItemProperty -Path $uacPath -ErrorAction SilentlyContinue
            $uacOriginal  = $uacProps.ConsentPromptBehaviorAdmin
            $deskOriginal = $uacProps.PromptOnSecureDesktop
            try {
                Set-ItemProperty -Path $uacPath -Name "ConsentPromptBehaviorAdmin" -Value 0 -ErrorAction SilentlyContinue
                Set-ItemProperty -Path $uacPath -Name "PromptOnSecureDesktop" -Value 0 -ErrorAction SilentlyContinue

                winget install -e --id $app --accept-package-agreements --accept-source-agreements --silent --disable-interactivity --source winget
                $code = $LASTEXITCODE

                if ($code -eq 0) {
                    # Aguarda o Discord System Helper concluir silenciosamente antes de restaurar o UAC
                    Start-Sleep -Seconds 15
                    Stop-Process -Name "Discord" -Force -ErrorAction SilentlyContinue
                }
            } finally {
                if ($null -ne $uacOriginal) {
                    Set-ItemProperty -Path $uacPath -Name "ConsentPromptBehaviorAdmin" -Value $uacOriginal -ErrorAction SilentlyContinue
                }
                if ($null -ne $deskOriginal) {
                    Set-ItemProperty -Path $uacPath -Name "PromptOnSecureDesktop" -Value $deskOriginal -ErrorAction SilentlyContinue
                }
            }
        } else {
            winget install -e --id $app --accept-package-agreements --accept-source-agreements --silent --disable-interactivity --source winget
            $code = $LASTEXITCODE
        }

        # 0 = Instalado | -1978335189 = Ja instalado/atualizado
        if ($code -ne 0 -and $code -ne -1978335189) {
            throw "Winget retornou codigo $code"
        }
    }
}

Invoke-Step "Configurar tecla Print e autostart do Flameshot" {
    Set-ItemProperty -Path "HKCU:\Control Panel\Keyboard" -Name PrintScreenKeyForSnippingEnabled -Value 0 -ErrorAction SilentlyContinue

    $flameshotExe = "C:\Program Files\Flameshot\bin\flameshot.exe"
    if (-not (Test-Path $flameshotExe)) {
        throw "Executavel do Flameshot nao encontrado em $flameshotExe"
    }

    $atalhoPath = Join-Path "C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup" "Flameshot.lnk"

    $wsh = New-Object -ComObject WScript.Shell
    $atalho = $wsh.CreateShortcut($atalhoPath)
    $atalho.TargetPath = $flameshotExe
    $atalho.WorkingDirectory = Split-Path $flameshotExe
    $atalho.IconLocation = "$flameshotExe,0"
    $atalho.Save()

    # Remove entrada antiga do Registro (se existir) para evitar inicializacao duplicada
    Remove-ItemProperty -Path "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run" -Name "Flameshot" -ErrorAction SilentlyContinue
}

# =====================================================================
# [5/6] Instalacao Segura: Zabbix Agent 2 e MeshCentral
# =====================================================================
Write-Log "`n[5/6] Instalando e configurando Zabbix Agent 2 e MeshCentral..." Cyan

Invoke-Step "Baixar e instalar Zabbix Agent 2" {
    $zabbixDir = "C:\Program Files\Zabbix Agent 2"
    $zabbixExe = Join-Path $zabbixDir "zabbix_agent2.exe"
    $zabbixSrv = Get-Service -Name "Zabbix Agent 2" -ErrorAction SilentlyContinue

    if ($zabbixSrv -and (Test-Path $zabbixExe)) {
        Write-Log "   [INFO] Zabbix Agent 2 ja esta instalado. Pulando MSI e atualizando configuracoes." DarkGray
    } else {
        # Remove conf/psk residuais de tentativas anteriores para evitar rollback 1603 no MSI
        Remove-Item -Path (Join-Path $zabbixDir "zabbix_agent2.conf") -Force -ErrorAction SilentlyContinue
        Remove-Item -Path (Join-Path $zabbixDir "zabbix_agent_key.psk") -Force -ErrorAction SilentlyContinue

        $zabbixUrl = "https://cdn.zabbix.com/zabbix/binaries/stable/6.4/6.4.13/zabbix_agent2-6.4.13-windows-amd64-openssl.msi"
        $zabbixMsi = Join-Path $TempDir "zabbix_agent2.msi"
        $zabbixLog = Join-Path $TempDir "zabbix_msi.log"
        Invoke-WebRequest -Uri $zabbixUrl -OutFile $zabbixMsi -UseBasicParsing -ErrorAction Stop

        $proc = Start-Process -FilePath "msiexec.exe" -ArgumentList "/i `"$zabbixMsi`" /qn /norestart SERVER=127.0.0.1 /l*v `"$zabbixLog`"" -Wait -PassThru -NoNewWindow
        if ($proc.ExitCode -ne 0 -and $proc.ExitCode -ne 3010) {
            $logPersistente = Join-Path $env:USERPROFILE "zabbix_msi_erro.log"
            if (Test-Path $zabbixLog) {
                Copy-Item -Path $zabbixLog -Destination $logPersistente -Force -ErrorAction SilentlyContinue
            }
            throw "msiexec retornou codigo $($proc.ExitCode) (detalhes salvos em $logPersistente)"
        }
    }
}

Invoke-Step "Baixar configuracao e chave PSK do Zabbix Agent 2" {
    $caminhoConf = "C:\Program Files\Zabbix Agent 2\zabbix_agent2.conf"
    $caminhoPsk  = "C:\Program Files\Zabbix Agent 2\zabbix_agent_key.psk"
    Invoke-WebRequest -Uri "$RepoUrl/zabbix/win_zabbix_agent2.conf" -Headers $RepoHeaders -OutFile $caminhoConf -UseBasicParsing -ErrorAction Stop
    Invoke-WebRequest -Uri "$RepoUrl/zabbix/key.psk" -Headers $RepoHeaders -OutFile $caminhoPsk -UseBasicParsing -ErrorAction Stop

    $srv = Get-Service -Name "Zabbix Agent 2" -ErrorAction Stop
    if ($srv.Status -eq 'Running') {
        Restart-Service -Name "Zabbix Agent 2" -ErrorAction Stop
    } else {
        Start-Service -Name "Zabbix Agent 2" -ErrorAction Stop
    }
}

Invoke-Step "Baixar e instalar MeshCentral" {
    $meshInstaller = Join-Path $TempDir "meshagent64-Windows-Consent.exe"
    Invoke-WebRequest -Uri "$RepoUrl/meshagent64-Windows-Consent.exe" -Headers $RepoHeaders -OutFile $meshInstaller -UseBasicParsing -ErrorAction Stop
    $proc = Start-Process -FilePath $meshInstaller -ArgumentList "-fullinstall" -Wait -PassThru -NoNewWindow
    if ($proc.ExitCode -ne 0) {
        throw "Instalador do Mesh retornou codigo $($proc.ExitCode)"
    }
}

# =====================================================================
# [6/6] Limpeza, Auditoria Final e Encerramento
# =====================================================================
Write-Log "`n[6/6] Limpando arquivos temporarios e pasta de instalacao..." Cyan

Set-Location -Path "C:\"
Start-Sleep -Seconds 2

if (Test-Path $TempDir) {
    Remove-Item -Path $TempDir -Recurse -Force -ErrorAction SilentlyContinue
}
Remove-MpPreference -ExclusionPath $TempDir -ErrorAction SilentlyContinue

if (Test-Path $PastaRepo) {
    Remove-Item -Path $PastaRepo -Recurse -Force -ErrorAction SilentlyContinue
    Write-Log "   [OK] Pasta $PastaRepo excluida com sucesso." Green
}

# Coleta do Checklist de Validacao
$DefenderExcl  = (Get-MpPreference -ErrorAction SilentlyContinue).ExclusionPath
$ExclMesh      = if ($DefenderExcl -contains "C:\Program Files\Mesh Agent") { "OK" } else { "AUSENTE" }
$ExclZabbix    = if ($DefenderExcl -contains "C:\Program Files\Zabbix Agent 2") { "OK" } else { "AUSENTE" }
$ZabbixSrv     = (Get-Service -Name "Zabbix Agent 2" -ErrorAction SilentlyContinue).Status
if (-not $ZabbixSrv) { $ZabbixSrv = "AUSENTE" }
$ZabbixConfOk  = if (Test-Path "C:\Program Files\Zabbix Agent 2\zabbix_agent2.conf") { "OK" } else { "AUSENTE" }
$ZabbixPskOk   = if (Test-Path "C:\Program Files\Zabbix Agent 2\zabbix_agent_key.psk") { "OK" } else { "AUSENTE" }
$MeshSrv       = (Get-Service -Name "Mesh Agent" -ErrorAction SilentlyContinue).Status
if (-not $MeshSrv) { $MeshSrv = "AUSENTE" }
$ChromeOk      = if (Test-Path "C:\Program Files\Google\Chrome\Application\chrome.exe") { "OK" } else { "AUSENTE" }
$FlameshotOk   = if (Test-Path "C:\Program Files\Flameshot\bin\flameshot.exe") { "OK" } else { "AUSENTE" }
$DiscordOk     = if (Test-Path (Join-Path $env:LOCALAPPDATA "Discord\Update.exe")) { "OK" } else { "AUSENTE" }
$AdobeOk       = if (Test-Path "C:\Program Files\Adobe\Acrobat DC\Acrobat\Acrobat.exe") { "OK" } else { "AUSENTE" }
$WallpaperOk   = if (Test-Path (Join-Path $env:USERPROFILE "Pictures\golfleet_wallpaper.png")) { "OK" } else { "AUSENTE" }

$DataFim   = Get-Date
$Diff      = $DataFim - $DataInicio
$TempoExec = "{0:00}h {1:00}m {2:00}s" -f [int]$Diff.TotalHours, $Diff.Minutes, $Diff.Seconds

try { $Host.UI.RawUI.WindowTitle = "Padronizacao Golfleet - Concluido ($TempoExec)" } catch {}

Write-Log "`n--- RESUMO DE VALIDACAO DA ESTACAO ---" Cyan
Write-Log "Hostname Ativo:     $HostnameAtual"
Write-Log "Google Chrome:      $ChromeOk"
Write-Log "Flameshot:          $FlameshotOk"
Write-Log "Discord:            $DiscordOk"
Write-Log "Adobe Reader:       $AdobeOk"
Write-Log "Zabbix Agent 2:     servico=$ZabbixSrv | conf=$ZabbixConfOk | psk=$ZabbixPskOk"
Write-Log "MeshCentral:        servico=$MeshSrv"
Write-Log "Defender Excl.:     Mesh=$ExclMesh | Zabbix=$ExclZabbix"
Write-Log "Wallpaper:          $WallpaperOk"

Write-Log "-------------------------------------------------------" Cyan
if ($Erros.Count -eq 0) {
    Write-Log "OPERACAO CONCLUIDA COM SUCESSO" Green
} else {
    Write-Log "OPERACAO FINALIZADA COM ALERTAS/ERROS (erros: $($Erros.Count))" Yellow
    Write-Log "--- RESUMO DOS ERROS ENCONTRADOS ---" Red
    foreach ($e in $Erros) {
        Write-Log $e Red
    }
}
Write-Log "-------------------------------------------------------" Cyan
Write-Log "Inicio:             $($DataInicio.ToString('dd/MM/yyyy HH:mm:ss'))"
Write-Log "Termino:            $($DataFim.ToString('dd/MM/yyyy HH:mm:ss'))"
Write-Log "Tempo Execucao:     $TempoExec"
Write-Log "Log salvo em:       $LogFile"
Write-Log "-------------------------------------------------------" Cyan

$reiniciar = Read-Host "`nDeseja reiniciar o computador agora? (s/n)"
if ($reiniciar -match '^[sS]') {
    Write-Log "Reboot: confirmado pelo operador. Reiniciando..." Yellow
    Restart-Computer -Force
} else {
    Write-Log "Reboot: cancelado pelo operador." Yellow
}
