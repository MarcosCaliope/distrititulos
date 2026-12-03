# Manutenções de dados

Registro de operações executadas diretamente no banco (fora do controle de versão, já que
não são mudanças de código/schema versionadas por migration — este app usa `db/schema.rb`
reverso-engenheirado, sem migrations).

## 2026-08-15 — Preenchimento de `cad_apresenta.scodcompensacao`

Contexto: campo `scodcompensacao` foi adicionado em `cad_apresenta` (ver commit
`a2e581f`, "Add new fields to cad_apresenta") mas ficou vazio para os registros já
existentes. Preenchido em duas passadas a partir de `cad_bancos`, usando a relação
`cad_bancos.cd2 = cad_apresenta.codigo` (o mesmo relacionamento já usado em
`GetApresentante`/`BuscaApresentante` no processo de importação de remessas, ver
`docs/importacao_remessas.md`).

**Passada 1 — código numérico do banco:**

```sql
UPDATE cad_apresenta a
SET scodcompensacao = b.codigo
FROM (
  SELECT cd2, MIN(codigo) AS codigo
  FROM cad_bancos
  WHERE cd2 IS NOT NULL AND trim(cd2) <> ''
  GROUP BY cd2
) b
WHERE a.codigo = b.cd2;
```

4.742 apresentantes atualizados. 16 apresentantes tinham mais de um banco com o mesmo `cd2`
(em parte por formatação diferente do mesmo código, ex: `000995` vs `995`; em parte bancos
genuinamente diferentes) — nesses casos, usado o menor `codigo` (`MIN`, ordem lexicográfica),
por decisão explícita do usuário.

**Passada 2 — código alfanumérico do banco (sobrescreve a passada 1 onde existir):**

```sql
UPDATE cad_apresenta a
SET scodcompensacao = b.codalfa
FROM cad_bancos b
WHERE a.codigo = b.cd2
  AND b.codalfa IS NOT NULL AND trim(b.codalfa) <> '';
```

1.922 apresentantes atualizados (substituindo o valor numérico da passada 1 pelo
alfanumérico, já que `codalfa` é a identificação preferencial quando existe). Sem
ambiguidade de `cd2` duplicado nesse subconjunto.

**Resultado final:** apresentantes cujo apresentante correspondente em `cad_bancos` tem
`codalfa` preenchido ficam com o código alfanumérico; os demais (sem `codalfa`) ficam com o
código numérico da passada 1; apresentantes sem nenhum banco com `cd2` correspondente
permanecem com `scodcompensacao` vazio.

## 2026-12-02 — Colunas aumentadas para a conversão do SIAC

Contexto: na conversão das bases do SIAC (`docs/conversao_siac.md`), alguns campos são maiores
que as colunas do app (ex.: 1.259 dos 2.834 nomes de apresentante de Maracanaú passam de 30
caracteres). Decisão do usuário: aumentar as colunas, em vez de truncar. O `db/schema.rb` e as
validações dos models já trazem os novos tamanhos; nas bases existentes foi preciso rodar:

```sql
ALTER TABLE cad_apresenta ALTER COLUMN nome TYPE varchar(50);     -- era 30
ALTER TABLE cad_devedor ALTER COLUMN endereco TYPE varchar(60);   -- era 35
ALTER TABLE cad_titulos ALTER COLUMN num_tit TYPE varchar(20);    -- era 15
ALTER TABLE cad_titulos ALTER COLUMN cedente TYPE varchar(50);    -- era 45
-- Na mesma data, depois da primeira conversão de Maracanaú:
ALTER TABLE cad_titulos ALTER COLUMN sacador TYPE varchar(50);    -- era 45 (10.116 cortes)
ALTER TABLE cad_apresenta ALTER COLUMN endereco TYPE varchar(40); -- era 30 (916 cortes)
ALTER TABLE cad_protesto ALTER COLUMN pro_fone TYPE varchar(14);  -- era 12 (3 cortes)
```

Aplicado em desenvolvimento nas bases `distrititulos` (Fortaleza, 0,9 s, sem reescrever a
tabela) e `distrititulos_maracanau`. **Falta aplicar em produção** em cada base de empresa já
existente. Os arquivos exportados não mudam: a exportação corta esses campos no tamanho fixo do
layout (cedente e sacador em 45, número do título em 11).

### `cad_titulos.sacador` em Fortaleza

Na base de Fortaleza, `sacador` era `character(45)`, e não `varchar` como as outras colunas. O
`db/schema.rb` registra os dois tipos da mesma forma, por isso as bases criadas a partir dele já
nascem com `varchar`. Trocar `character(45)` por `varchar(50)` reescreve a tabela inteira
(4,3 GB, 5,7 milhões de títulos), com `cad_titulos` travada para leitura e escrita durante a
reescrita. Em desenvolvimento, em 02/12/2026, levou 23 minutos com o servidor livre. Uma tentativa
anterior, disputando disco com a conversão do SIAC, passou de 1 hora e foi desfeita. Os espaços
que o `character` completava à direita sumiram.

**Em produção**, rodar fora do horário de uso, sem nada pesado em paralelo no servidor, e sem
`statement_timeout` curto:

```sql
ALTER TABLE cad_titulos ALTER COLUMN sacador TYPE varchar(50);
```

## 2026-12-03 — Maracanaú: cartórios ativos e protocolos dos títulos sem cartório

Contexto: a primeira versão da conversão do SIAC deixou os 3 cartórios de Maracanaú sem
`ativa_sc_titulos`, e a distribuição recusava rodar. Também deu aos 275 títulos sem cartório o
protocolo `01<iCodigo com 8 dígitos>`, que a distribuição prefixaria de novo, passando de 10
caracteres. A conversão foi corrigida (`docs/conversao_siac.md`). Na base de desenvolvimento
`distrititulos_maracanau`, já convertida, os dados foram ajustados direto, sem converter de novo:

```sql
UPDATE cad_protesto p SET ativa_sc_titulos = (trim(coalesce(s.seventual, '')) <> 'S')
FROM siac.tblcartorios s WHERE trim(s.icodigo) = p.pro_id;                        -- 3 linhas
UPDATE cad_titulos SET protocolo = ltrim(substr(protocolo, 3), '0')
WHERE cartorio IS NULL AND length(protocolo) = 10 AND protocolo LIKE '01%';        -- 275 linhas
```

Antes, foi conferido que nenhum protocolo novo colidia com um existente e que nenhum devedor
solidário apontava para esses títulos. Uma conversão nova, em produção, já grava assim.

## 2026-12-03 — `cad_empresa.cvalordistrib`

Contexto: a exportação no layout do SIAC (`docs/exportacao_titulos.md`) escreve o valor da
distribuição da empresa (`tblEmpresa.cValorDistrib` no SIAC) em cada linha de detalhe. A coluna foi
acrescentada ao `db/schema.rb`, e a conversão do SIAC a preenche. Nas bases existentes:

```sql
ALTER TABLE cad_empresa ADD COLUMN cvalordistrib double precision;
-- Maracanaú (base já convertida), a partir do staging:
UPDATE cad_empresa SET cvalordistrib = (SELECT cvalordistrib::double precision FROM siac.tblempresa LIMIT 1);
```

Aplicado em desenvolvimento em `distrititulos` (fica vazio, Fortaleza não usa) e em
`distrititulos_maracanau` (22,77). **Falta aplicar em produção.**

## 2026-12-03 — Maracanaú: não inserir título rejeitado

Contexto: no SIAC de Maracanaú, `iReorganizaTitulos = 1` (desde 17/01/2017): o título que não passa
nas críticas não é inserido. O importador passou a respeitar a opção equivalente,
`cad_empresa.binseretitulorejeitado`, e a conversão a preenche. Na base de desenvolvimento
`distrititulos_maracanau`, já convertida:

```sql
UPDATE cad_empresa SET binseretitulorejeitado = (SELECT trim(ireorganizatitulos) <> '1' FROM siac.tblempresa LIMIT 1);
```

Uma conversão nova, em produção, já grava assim.

## 2026-12-03 — `cad_empresa.brejeitavencidoumano`

Opção da empresa para rejeitar, na importação, título vencido há mais de 1 ano. Vazia = não rejeita.
Aplicado em desenvolvimento em `distrititulos` e `distrititulos_maracanau`. **Falta aplicar em
produção:**

```sql
ALTER TABLE cad_empresa ADD COLUMN brejeitavencidoumano boolean;
```

## 2026-12-03 — `cad_apresenta.bvalcda`

Isenta o apresentante da rejeição de título vencido há mais de 1 ano (o `bValCDA` do SIAC). A conversão
preenche. Aplicado em desenvolvimento em `distrititulos` e `distrititulos_maracanau`. **Falta aplicar em
produção:**

```sql
ALTER TABLE cad_apresenta ADD COLUMN bvalcda boolean;
-- Só em base já convertida do SIAC (Maracanaú em desenvolvimento, 9 apresentantes isentos):
UPDATE cad_apresenta a SET bvalcda = (trim(s.bvalcda) = '1') FROM siac.tblapresentantes s WHERE trim(s.icodigo) = a.codigo;
```
