-- 012. Devolução parcial de venda || Monólito (back-end)  [passo 2 do caixa / decisão D-D, opção 2]
-- - devolucao: cabeçalho (venda de origem, caixa onde foi feita, quem, forma de reembolso, motivo, valor total).
--   A venda continua CONCLUIDA; o cancelamento total segue a 011.
-- - devolucao_item: produto, quantidade e valor devolvidos; retorna_estoque por item (volta ao estoque ou não).
-- - movimento_caixa.id_devolucao: liga o DEVOLUCAO_DINHEIRO à devolução (opcional: o cancelamento total não tem).
-- - movimento_estoque.tipo: novo valor DEVOLUCAO (item devolvido que volta ao estoque).
-- - vw_caixa_resumo: nova coluna estornos_eletronicos (reembolso em forma não dinheiro e não fiado, pelo caixa
--   da devolução); a fórmula do esperado em dinheiro NÃO muda.
-- Regras propositalmente em aberto (o schema aceita os dois lados): forma de reembolso qualquer, item volta ou
-- não ao estoque, devolução em caixa diferente do da venda. Ficam no serviço: quantidade devolvida não passa da
-- vendida; soma dos itens = valor_total (MySQL não tem CHECK entre tabelas; ver ANDAMENTO.md, D-E).
-- O back-end atual não usa estas tabelas: nada dele quebra.
-- Idempotente: pode ser executado mais de uma vez sem erro.
USE adega_underground;
SET NAMES utf8mb4;

-- ---------------------------------------------------------------------------
-- Auxiliares de idempotência (criados e removidos dentro deste script; nada fica no banco).
-- ---------------------------------------------------------------------------
DELIMITER $$

DROP PROCEDURE IF EXISTS adega_mig_add_column$$
CREATE PROCEDURE adega_mig_add_column(IN p_table VARCHAR(64), IN p_column VARCHAR(64), IN p_definition TEXT)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS
                   WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND COLUMN_NAME = p_column) THEN
        SET @adega_sql = CONCAT('ALTER TABLE `', p_table, '` ADD COLUMN `', p_column, '` ', p_definition);
        PREPARE adega_stmt FROM @adega_sql;
        EXECUTE adega_stmt;
        DEALLOCATE PREPARE adega_stmt;
    END IF;
END$$

-- Chave estrangeira ou CHECK: p_tail é o que vem depois de "ADD CONSTRAINT <nome> ".
DROP PROCEDURE IF EXISTS adega_mig_add_constraint$$
CREATE PROCEDURE adega_mig_add_constraint(IN p_table VARCHAR(64), IN p_name VARCHAR(64), IN p_tail TEXT)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
                   WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND CONSTRAINT_NAME = p_name) THEN
        SET @adega_sql = CONCAT('ALTER TABLE `', p_table, '` ADD CONSTRAINT `', p_name, '` ', p_tail);
        PREPARE adega_stmt FROM @adega_sql;
        EXECUTE adega_stmt;
        DEALLOCATE PREPARE adega_stmt;
    END IF;
END$$

-- Acrescenta um valor a uma coluna ENUM se ele ainda não estiver no tipo (p_definition = definição completa).
DROP PROCEDURE IF EXISTS adega_mig_add_enum_value$$
CREATE PROCEDURE adega_mig_add_enum_value(IN p_table VARCHAR(64), IN p_column VARCHAR(64),
                                          IN p_value VARCHAR(64), IN p_definition TEXT)
BEGIN
    IF EXISTS (SELECT 1 FROM information_schema.COLUMNS
               WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND COLUMN_NAME = p_column
                 AND COLUMN_TYPE NOT LIKE CONCAT('%''', p_value, '''%')) THEN
        SET @adega_sql = CONCAT('ALTER TABLE `', p_table, '` MODIFY COLUMN `', p_column, '` ', p_definition);
        PREPARE adega_stmt FROM @adega_sql;
        EXECUTE adega_stmt;
        DEALLOCATE PREPARE adega_stmt;
    END IF;
END$$

DELIMITER ;


-- ---------------------------------------------------------------------------
-- Devolução (cabeçalho). id_caixa = caixa onde a devolução foi feita (pode ser diferente do da venda).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS devolucao (
    id_devolucao INT PRIMARY KEY AUTO_INCREMENT,
    id_evento INT NOT NULL,
    id_caixa INT NOT NULL,
    id_funcionario INT NOT NULL,
    id_forma_reembolso INT NOT NULL,
    motivo VARCHAR(255) NOT NULL,
    valor_total DECIMAL(10,2) NOT NULL,
    criado_em DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_devolucao_evento FOREIGN KEY (id_evento) REFERENCES tbl_evento(id_evento),
    CONSTRAINT fk_devolucao_caixa FOREIGN KEY (id_caixa) REFERENCES caixa(id_caixa),
    CONSTRAINT fk_devolucao_funcionario FOREIGN KEY (id_funcionario) REFERENCES tbl_funcionario(id_funcionario),
    CONSTRAINT fk_devolucao_forma_reembolso FOREIGN KEY (id_forma_reembolso) REFERENCES dmsao_forma_pagamento(id_forma_pagamento),
    CONSTRAINT chk_devolucao_valor CHECK (valor_total >= 0),
    CONSTRAINT chk_devolucao_motivo CHECK (CHAR_LENGTH(TRIM(motivo)) > 0),
    INDEX idx_devolucao_evento (id_evento),
    INDEX idx_devolucao_caixa (id_caixa, criado_em)
);

-- ---------------------------------------------------------------------------
-- Itens devolvidos. O mesmo produto pode aparecer em duas linhas (ex.: 1 volta ao estoque, 1 avariado).
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS devolucao_item (
    id_devolucao_item INT PRIMARY KEY AUTO_INCREMENT,
    id_devolucao INT NOT NULL,
    id_produto INT NOT NULL,
    quantidade INT NOT NULL,
    valor DECIMAL(10,2) NOT NULL,
    retorna_estoque TINYINT(1) NOT NULL,
    CONSTRAINT fk_devolucao_item_devolucao FOREIGN KEY (id_devolucao) REFERENCES devolucao(id_devolucao),
    CONSTRAINT fk_devolucao_item_produto FOREIGN KEY (id_produto) REFERENCES tbl_produto(id_produto),
    CONSTRAINT chk_devolucao_item_quantidade CHECK (quantidade > 0),
    CONSTRAINT chk_devolucao_item_valor CHECK (valor >= 0),
    CONSTRAINT chk_devolucao_item_retorna CHECK (retorna_estoque IN (0, 1)),
    INDEX idx_devolucao_item_devolucao (id_devolucao),
    INDEX idx_devolucao_item_produto (id_produto)
);

-- ---------------------------------------------------------------------------
-- movimento_caixa: vínculo opcional com a devolução. Só DEVOLUCAO_DINHEIRO pode tê-lo; o D-A da 011
-- (DEVOLUCAO_DINHEIRO <=> id_evento) continua valendo, então o dinheiro devolvido sempre tem a venda.
-- ---------------------------------------------------------------------------
CALL adega_mig_add_column('movimento_caixa', 'id_devolucao', 'INT NULL');
CALL adega_mig_add_constraint('movimento_caixa', 'fk_movimento_caixa_devolucao',
    'FOREIGN KEY (id_devolucao) REFERENCES devolucao(id_devolucao)');
CALL adega_mig_add_constraint('movimento_caixa', 'chk_movimento_caixa_devolucao',
    'CHECK (id_devolucao IS NULL OR tipo = ''DEVOLUCAO_DINHEIRO'')');

-- ---------------------------------------------------------------------------
-- movimento_estoque: item devolvido que volta ao estoque.
-- ---------------------------------------------------------------------------
CALL adega_mig_add_enum_value('movimento_estoque', 'tipo', 'DEVOLUCAO',
    'ENUM(''ENTRADA'',''VENDA'',''CANCELAMENTO'',''PERDA'',''AMOSTRA'',''AJUSTE'',''ABERTURA_GARRAFA'',''DEVOLUCAO'') NOT NULL');

-- ---------------------------------------------------------------------------
-- vw_caixa_resumo: + estornos_eletronicos (coluna nova no fim; as demais e o esperado não mudam).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE VIEW vw_caixa_resumo AS
SELECT t.*,
       t.valor_contado - t.valor_esperado_calculado AS diferenca_calculada
FROM (
    SELECT c.id_caixa,
           c.id_funcionario_responsavel,
           c.status,
           c.aberto_em,
           c.fechado_em,
           c.fundo_inicial,
           COALESCE(r.dinheiro, 0)   AS recebimentos_dinheiro,
           COALESCE(r.eletronico, 0) AS recebimentos_eletronicos,
           COALESCE(m.entradas, 0)   AS entradas_adicionais,
           COALESCE(m.sangrias, 0)   AS sangrias,
           COALESCE(m.devolucoes, 0) AS devolucoes_dinheiro,
           c.fundo_inicial + COALESCE(r.dinheiro, 0) + COALESCE(m.entradas, 0)
               - COALESCE(m.sangrias, 0) - COALESCE(m.devolucoes, 0) AS valor_esperado_calculado,
           c.valor_contado,
           COALESCE(r.eletronico_cancelado, 0) AS recebimentos_eletronicos_cancelados,
           COALESCE(d.estornos_eletronicos, 0) AS estornos_eletronicos
    FROM caixa c
    LEFT JOIN (
        SELECT e.id_caixa,
               SUM(IF(f.eh_dinheiro = 1, ep.valor_aplicado, 0)) AS dinheiro,
               SUM(IF(f.eh_dinheiro = 0 AND f.gera_saldo_devedor = 0, ep.valor_aplicado, 0)) AS eletronico,
               SUM(IF(f.eh_dinheiro = 0 AND f.gera_saldo_devedor = 0 AND e.status = 'CANCELADA',
                      ep.valor_aplicado, 0)) AS eletronico_cancelado
        FROM tbl_evento e
        JOIN evento_pagamento ep ON ep.id_evento = e.id_evento
        JOIN dmsao_forma_pagamento f ON f.id_forma_pagamento = ep.id_forma_pagamento
        WHERE e.id_caixa IS NOT NULL
        GROUP BY e.id_caixa
    ) r ON r.id_caixa = c.id_caixa
    LEFT JOIN (
        SELECT id_caixa,
               SUM(IF(tipo = 'ENTRADA_ADICIONAL', valor, 0)) AS entradas,
               SUM(IF(tipo = 'SANGRIA', valor, 0)) AS sangrias,
               SUM(IF(tipo = 'DEVOLUCAO_DINHEIRO', valor, 0)) AS devolucoes
        FROM movimento_caixa
        GROUP BY id_caixa
    ) m ON m.id_caixa = c.id_caixa
    LEFT JOIN (
        SELECT dv.id_caixa,
               SUM(dv.valor_total) AS estornos_eletronicos
        FROM devolucao dv
        JOIN dmsao_forma_pagamento f ON f.id_forma_pagamento = dv.id_forma_reembolso
        WHERE f.eh_dinheiro = 0 AND f.gera_saldo_devedor = 0
        GROUP BY dv.id_caixa
    ) d ON d.id_caixa = c.id_caixa
) t;


DELIMITER $$
DROP PROCEDURE IF EXISTS adega_mig_add_column$$
DROP PROCEDURE IF EXISTS adega_mig_add_constraint$$
DROP PROCEDURE IF EXISTS adega_mig_add_enum_value$$
DELIMITER ;
