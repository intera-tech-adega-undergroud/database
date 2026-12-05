-- 019. Composição do combo gravada na venda || Monólito (back-end)  [item 15]
-- evento_combo_item: para cada combo vendido, os componentes e quantidades usados NAQUELA venda (fotografia da
-- tbl_combo no momento da venda). Serve à devolução parcial de combo e a relatórios mesmo que o combo mude depois.
--   id_evento, id_combo           -> FK composta para item_evento (id_evento, id_produto): o combo precisa ser
--                                    um item da própria venda.
--   id_componente                 -> FK para tbl_produto.
--   quantidade_por_combo          -> unidades do componente em 1 combo (> 0).
--   quantidade_total              -> unidades baixadas na venda (> 0, múltiplo de quantidade_por_combo);
--                                    = quantidade_por_combo x item_evento.quantidade (regra do serviço: o MySQL não
--                                    tem CHECK entre tabelas).
--   PK (id_evento, id_combo, id_componente): também é o índice por evento (prefixo id_evento) e por item da venda.
--   idx_evento_combo_item_componente: "em quais vendas este componente saiu via combo".
-- Sem backfill: vendas antigas de combo ficam sem linhas (a baixa delas continua em movimento_estoque).
-- Tabela nova e vazia: não há linhas atuais para violar os CHECKs.
-- O back-end atual não usa esta tabela: nada dele quebra.
-- Idempotente: pode ser executado mais de uma vez sem erro.
USE adega_underground;
SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS evento_combo_item (
    id_evento INT NOT NULL,
    id_combo INT NOT NULL,
    id_componente INT NOT NULL,
    quantidade_por_combo INT NOT NULL,
    quantidade_total INT NOT NULL,
    PRIMARY KEY (id_evento, id_combo, id_componente),
    CONSTRAINT fk_evento_combo_item_item FOREIGN KEY (id_evento, id_combo)
        REFERENCES item_evento(id_evento, id_produto),
    CONSTRAINT fk_evento_combo_item_componente FOREIGN KEY (id_componente) REFERENCES tbl_produto(id_produto),
    CONSTRAINT chk_evento_combo_item_quantidade CHECK (
        quantidade_por_combo > 0 AND quantidade_total > 0 AND MOD(quantidade_total, quantidade_por_combo) = 0),
    CONSTRAINT chk_evento_combo_item_sem_auto_referencia CHECK (id_combo <> id_componente),
    INDEX idx_evento_combo_item_componente (id_componente)
);
