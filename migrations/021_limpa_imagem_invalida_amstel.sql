-- 021. Limpa a imagem inválida do seed (Cerveja Amstel Latão) || Monólito (back-end)
-- O seed gravava tbl_produto.imagem = 'amstel_latao.png', que não é URL e é rejeitado pelo front-end.
-- O script_create_database.sql passou a inserir NULL; esta migration corrige bancos que já têm o valor antigo.
-- Só dados: não muda colunas, índices nem constraints; o back-end atual não é afetado.
-- Atinge somente linhas com exatamente esse valor (outros produtos e imagens já trocadas não mudam).
-- O trigger trg_produto_historico_preco_bu (008) não grava histórico: o preço não muda.
-- Idempotente: na segunda execução o WHERE não encontra nada e nenhuma linha é alterada.
USE adega_underground;
SET NAMES utf8mb4;

UPDATE tbl_produto SET imagem = NULL WHERE imagem = 'amstel_latao.png';
