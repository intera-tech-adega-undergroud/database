-- 018. Promoção por produto ou categoria, aplicada no item da venda || Monólito (back-end)  [item 16 / D-Q = 1]
-- - promocao: alvo PRODUTO (id_produto) ou CATEGORIA (id_categoria), tipo_beneficio, valor, vigência
--   [inicio_vigencia, fim_vigencia), ativo, quem criou e quando.
--   tipo_beneficio é VARCHAR (não ENUM): um tipo novo (ex.: happy hour, leve X pague Y) entra trocando só o CHECK
--   chk_promocao_tipo_beneficio numa migration nova, sem ALTER do tipo da coluna. Hoje:
--     PERCENTUAL  valor = % de desconto sobre o preço cheio da unidade (0 < valor <= 100)
--     VALOR       valor = R$ de desconto por unidade (valor > 0)
-- - item_evento (colunas novas, todas opcionais ou com DEFAULT; o back-end atual não as mapeia):
--     preco_cheio        preço de tabela da unidade no momento da venda; NULL = linha antiga / sem registro de
--                        promoção (vale como "sem promoção")
--     desconto_promocao  desconto da promoção na LINHA inteira, em R$ (quantidade x desconto por unidade);
--                        DEFAULT 0
--     id_promocao        promoção aplicada (FK opcional)
--   Regras (CHECK):
--     chk_item_evento_subtotal  subtotal_item = quantidade x preco_unitario (quando os dois existem)
--     chk_item_evento_promocao  preco_cheio NULL => sem promoção (id_promocao NULL e desconto 0);
--                               preco_cheio preenchido => preco_unitario = preco_cheio - desconto por unidade,
--                               ou seja, desconto_promocao = quantidade x (preco_cheio - preco_unitario) >= 0;
--                               desconto > 0 exige id_promocao.
--   Significado mantido: tbl_evento.subtotal = soma dos subtotal_item (agora já promocionais) e
--   total = subtotal - desconto manual (chk_evento_total não muda). Nenhum dado antigo é reescrito.
-- Linhas atuais que violariam os CHECKs de item_evento (rode antes, só SELECT):
--   SELECT COUNT(*) FROM item_evento
--   WHERE preco_unitario IS NOT NULL AND subtotal_item IS NOT NULL AND subtotal_item <> quantidade * preco_unitario;
--   (chk_item_evento_promocao não tem como ser violado por linhas antigas: colunas novas nascem NULL/0.)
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

-- CHECK que só entra se nenhuma linha atual o violar (p_violation = condição das linhas ruins).
DROP PROCEDURE IF EXISTS adega_mig_add_check_if_clean$$
CREATE PROCEDURE adega_mig_add_check_if_clean(IN p_table VARCHAR(64), IN p_name VARCHAR(64),
                                              IN p_expr TEXT, IN p_violation TEXT)
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
                   WHERE CONSTRAINT_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND CONSTRAINT_NAME = p_name) THEN
        SET @adega_sql = CONCAT('SELECT COUNT(*) INTO @adega_violacoes FROM `', p_table, '` WHERE ', p_violation);
        PREPARE adega_stmt FROM @adega_sql;
        EXECUTE adega_stmt;
        DEALLOCATE PREPARE adega_stmt;
        IF @adega_violacoes = 0 THEN
            SET @adega_sql = CONCAT('ALTER TABLE `', p_table, '` ADD CONSTRAINT `', p_name, '` CHECK (', p_expr, ')');
            PREPARE adega_stmt FROM @adega_sql;
            EXECUTE adega_stmt;
            DEALLOCATE PREPARE adega_stmt;
        ELSE
            SELECT CONCAT('AVISO: constraint ', p_name, ' NAO criada; ', @adega_violacoes,
                          ' linha(s) de ', p_table, ' violam a regra. Corrija os dados e execute de novo.') AS aviso;
        END IF;
    END IF;
END$$

DELIMITER ;


-- ---------------------------------------------------------------------------
-- Promoção. Vigência semiaberta: vale quando inicio_vigencia <= instante < fim_vigencia.
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS promocao (
    id_promocao INT PRIMARY KEY AUTO_INCREMENT,
    nome VARCHAR(100) NOT NULL,
    alvo VARCHAR(20) NOT NULL,
    id_produto INT NULL,
    id_categoria INT NULL,
    tipo_beneficio VARCHAR(30) NOT NULL,
    valor DECIMAL(10,2) NOT NULL,
    inicio_vigencia DATETIME NOT NULL,
    fim_vigencia DATETIME NOT NULL,
    ativo TINYINT(1) NOT NULL DEFAULT 1,
    id_funcionario_criador INT NOT NULL,
    criado_em DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT fk_promocao_produto FOREIGN KEY (id_produto) REFERENCES tbl_produto(id_produto),
    CONSTRAINT fk_promocao_categoria FOREIGN KEY (id_categoria) REFERENCES dmsao_categoria(id_categoria),
    CONSTRAINT fk_promocao_criador FOREIGN KEY (id_funcionario_criador) REFERENCES tbl_funcionario(id_funcionario),
    CONSTRAINT chk_promocao_nome CHECK (CHAR_LENGTH(TRIM(nome)) > 0),
    CONSTRAINT chk_promocao_alvo CHECK (
        (alvo = 'PRODUTO' AND id_produto IS NOT NULL AND id_categoria IS NULL)
        OR (alvo = 'CATEGORIA' AND id_categoria IS NOT NULL AND id_produto IS NULL)),
    CONSTRAINT chk_promocao_tipo_beneficio CHECK (tipo_beneficio IN ('PERCENTUAL', 'VALOR')),
    CONSTRAINT chk_promocao_valor CHECK (valor > 0 AND (tipo_beneficio <> 'PERCENTUAL' OR valor <= 100)),
    CONSTRAINT chk_promocao_vigencia CHECK (fim_vigencia > inicio_vigencia),
    CONSTRAINT chk_promocao_ativo CHECK (ativo IN (0, 1)),
    INDEX idx_promocao_vigencia (ativo, inicio_vigencia, fim_vigencia)
);

-- ---------------------------------------------------------------------------
-- item_evento: preço cheio, desconto da promoção na linha e promoção aplicada.
-- ---------------------------------------------------------------------------
CALL adega_mig_add_column('item_evento', 'preco_cheio', 'DECIMAL(10,2) NULL');
CALL adega_mig_add_column('item_evento', 'desconto_promocao', 'DECIMAL(10,2) NOT NULL DEFAULT 0');
CALL adega_mig_add_column('item_evento', 'id_promocao', 'INT NULL');
CALL adega_mig_add_constraint('item_evento', 'fk_item_evento_promocao',
    'FOREIGN KEY (id_promocao) REFERENCES promocao(id_promocao)');

CALL adega_mig_add_check_if_clean('item_evento', 'chk_item_evento_subtotal',
    'preco_unitario IS NULL OR subtotal_item IS NULL OR subtotal_item = quantidade * preco_unitario',
    'preco_unitario IS NOT NULL AND subtotal_item IS NOT NULL AND subtotal_item <> quantidade * preco_unitario');

CALL adega_mig_add_check_if_clean('item_evento', 'chk_item_evento_promocao',
    '(preco_cheio IS NULL AND id_promocao IS NULL AND desconto_promocao = 0)
     OR (preco_cheio IS NOT NULL AND preco_unitario IS NOT NULL AND preco_cheio >= preco_unitario
         AND desconto_promocao = quantidade * (preco_cheio - preco_unitario)
         AND (desconto_promocao = 0 OR id_promocao IS NOT NULL))',
    'NOT ((preco_cheio IS NULL AND id_promocao IS NULL AND desconto_promocao = 0)
     OR (preco_cheio IS NOT NULL AND preco_unitario IS NOT NULL AND preco_cheio >= preco_unitario
         AND desconto_promocao = quantidade * (preco_cheio - preco_unitario)
         AND (desconto_promocao = 0 OR id_promocao IS NOT NULL)))');


DELIMITER $$
DROP PROCEDURE IF EXISTS adega_mig_add_column$$
DROP PROCEDURE IF EXISTS adega_mig_add_constraint$$
DROP PROCEDURE IF EXISTS adega_mig_add_check_if_clean$$
DELIMITER ;
