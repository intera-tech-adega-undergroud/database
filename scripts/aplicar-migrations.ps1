# scripts/aplicar-migrations.ps1
# Faz backup do banco adega_underground, aplica as migrations 011 a 023 (nessa ordem) e roda os
# cenarios de aceite de validacao/ que existirem. Execute na RAIZ do repositorio `database`:
#   .\scripts\aplicar-migrations.ps1
# (o script tambem funciona chamado de outra pasta: ele entra na raiz do repositorio sozinho).
# A senha do MySQL e pedida no terminal (nao fica gravada em arquivo).
# Se o mysql nao estiver no PATH, passe a pasta bin:
#   .\scripts\aplicar-migrations.ps1 -MysqlBin "C:\Program Files\MySQL\MySQL Server 8.4\bin"
# Para so aplicar (sem os cenarios): .\scripts\aplicar-migrations.ps1 -SemCenarios
# ATENCAO: os cenarios rodam os testes dentro de transacao com ROLLBACK, mas aplicam de novo as migrations
# 011, 012, 015 a 019, 022 e 023 (idempotentes). Rode em banco de desenvolvimento.
# Codigo de saida: 0 = tudo certo; 1 = algum cenario falhou (as migrations ja foram aplicadas).

param(
    [string]$MysqlBin = "",
    [string]$Usuario = "root",
    [switch]$SemCenarios
)

$ErrorActionPreference = "Stop"

# Raiz do repositorio = pasta acima de scripts/. Todos os caminhos abaixo sao relativos a ela.
$raiz = Split-Path -Parent $PSScriptRoot
Push-Location $raiz

# Saida do mysql chega em UTF-8; sem isto o PowerShell mostra a acentuacao quebrada.
$encodingOriginal = [Console]::OutputEncoding
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$falhas = @()

try {
    if ($MysqlBin -ne "") { $env:Path = "$MysqlBin;$env:Path" }
    foreach ($cmd in @("mysql", "mysqldump")) {
        if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
            throw "$cmd nao encontrado no PATH. Use -MysqlBin com a pasta bin do MySQL."
        }
    }
    if (-not (Test-Path "migrations\011_caixa_movimentos_e_cancelamento.sql")) {
        throw "Pasta migrations\ nao encontrada em $raiz. O script precisa ficar em <repositorio>\scripts\."
    }

    $segura = Read-Host "Senha do MySQL ($Usuario)" -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($segura)
    $env:MYSQL_PWD = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)

    # Backup na raiz do repositorio (backup-*.sql esta no .gitignore: contem dados, nunca versionar).
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $backup = "backup-adega_underground-$stamp.sql"
    Write-Host "== Backup em $raiz\$backup" -ForegroundColor Cyan
    cmd /c "mysqldump -u $Usuario --routines --triggers --single-transaction --default-character-set=utf8mb4 --result-file=$backup adega_underground"
    if ($LASTEXITCODE -ne 0) { throw "Backup falhou. Nada foi alterado." }

    foreach ($m in @(
        "migrations\011_caixa_movimentos_e_cancelamento.sql",
        "migrations\012_devolucao_parcial.sql",
        "migrations\013_indices_listagem_caixa.sql",
        "migrations\014_indices_dashboard.sql",
        "migrations\015_perdas_indices_e_motivo_volume.sql",
        "migrations\016_recebimento_fiado_no_caixa.sql",
        "migrations\017_endurecimento_estoque_combo_indices.sql",
        "migrations\018_promocao.sql",
        "migrations\019_composicao_combo_na_venda.sql",
        "migrations\020_custo_unitario_item_evento.sql",
        "migrations\021_limpa_imagem_invalida_amstel.sql",
        "migrations\022_composicao_drink_ml.sql",
        "migrations\023_custo_total_movimentos.sql")) {
        if (-not (Test-Path $m)) { throw "Migration $m nao encontrada." }
        Write-Host "== Aplicando $m" -ForegroundColor Cyan
        cmd /c "mysql --default-character-set=utf8mb4 -u $Usuario < $m"
        if ($LASTEXITCODE -ne 0) { throw "Falhou em $m. Restaure o backup $backup se necessario." }
    }

    if (-not $SemCenarios) {
        # Ordem importa: o passo 2 aplica a 011; a devolucao parcial e a 015 exigem a 011; 016 e 017 exigem a 012; 019 exige a 017; 022 exige a 017 e a 019; 023 exige a 015 e a 017.
        foreach ($c in @(
            "validacao\cenarios_aceite_step0.sql",
            "validacao\cenarios_aceite_caixa_passo2.sql",
            "validacao\cenarios_aceite_devolucao_parcial.sql",
            "validacao\cenarios_aceite_migration_015.sql",
            "validacao\cenarios_aceite_migration_016.sql",
            "validacao\cenarios_aceite_migration_017.sql",
            "validacao\cenarios_aceite_migration_018.sql",
            "validacao\cenarios_aceite_migration_019.sql",
            "validacao\cenarios_aceite_migration_022.sql",
            "validacao\cenarios_aceite_migration_023.sql")) {
            if (-not (Test-Path $c)) {
                Write-Host "== Cenarios: $c nao existe; pulando" -ForegroundColor Yellow
                continue
            }
            Write-Host "== Cenarios: $c" -ForegroundColor Cyan
            # cmd junta stderr no stdout: avisos do mysql nao viram erro do PowerShell.
            # O source usa / porque roda dentro do cliente mysql.
            $arquivo = $c -replace '\\', '/'
            $saida = cmd /c "mysql --default-character-set=utf8mb4 -u $Usuario -e ""source $arquivo"" 2>&1"
            $codigo = $LASTEXITCODE
            $saida | Select-Object -Last 3 | ForEach-Object { Write-Host $_ }

            # Conferencia sem depender de acentos: codigo de saida 0, resumo com "PASSARAM" e nenhuma linha FAIL.
            $texto = ($saida | Out-String)
            $passou = ($codigo -eq 0) -and ($texto -match 'PASSARAM') -and -not ($texto -match '\bFAIL\b')
            if ($passou) {
                Write-Host "   OK: todos os cenarios passaram" -ForegroundColor Green
            } else {
                Write-Host "   FALHA em $c (codigo de saida $codigo). Veja a saida completa acima ou rode o arquivo manualmente." -ForegroundColor Red
                $saida | Where-Object { $_ -match '\bFAIL\b|ERROR' } | ForEach-Object { Write-Host "   $_" -ForegroundColor Red }
                $falhas += $c
            }
        }
    }

    if ($falhas.Count -gt 0) {
        Write-Host "== Migrations aplicadas, mas $($falhas.Count) arquivo(s) de cenarios falharam. Backup: $raiz\$backup" -ForegroundColor Red
    } else {
        Write-Host "== Concluido. Backup: $raiz\$backup" -ForegroundColor Green
    }
}
finally {
    Remove-Item Env:\MYSQL_PWD -ErrorAction SilentlyContinue
    [Console]::OutputEncoding = $encodingOriginal
    Pop-Location
}

if ($falhas.Count -gt 0) { exit 1 }
exit 0
