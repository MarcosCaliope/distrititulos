# Conversão do staging do SIAC

Segundo passo da integração do SIAC Distribuição (`docs/integracao_siac.md`): converte as
tabelas copiadas do `.mdb` para o staging `siac.*` (`docs/importacao_tabelas.md`) nas tabelas do
app, na base da empresa (`docs/multiempresa.md`).

```bash
bin/rails siac:converter SHARD=maracanau                 # usa o arquivo .mdb cadastrado na empresa
bin/rails siac:converter SHARD=maracanau ARQUIVO=/mnt/d/SIAC/Distribuicao/Dados/distrititulos.mdb
bin/rails siac:converter SHARD=maracanau REFAZER=sim     # apaga a conversão anterior e converte de novo
```

`ConversaoSiac` roda numa transação só: ou converte tudo, ou nada. Ela recusa a base de
Fortaleza, exige o staging das 8 tabelas do arquivo e recusa uma base que já tenha títulos, a
não ser com `REFAZER=sim`. Com ele, a conversão antes apaga `tbldevedorsolidario`,
`tblremessas`, `cad_titulos`, `cad_devedor`, `cad_apresenta`, `tbldistribuicao`,
`cad_protesto`, `cad_distribuidor` e `cad_empresa` daquela base. Os cadastros de referência
(`cad_tipostit`, `cad_faixas` etc.) não são apagados.

## Ordem e regras

| Passo | Destino | Regra |
| --- | --- | --- |
| Empresa | `cad_empresa` (`emp_id = "1"`) | De `tblEmpresa`; `scodmunicipio` faz o app tratar a empresa como fora de Fortaleza. `binseretitulorejeitado` fica desligada quando `iReorganizaTitulos = 1` |
| Cartórios | `cad_protesto`, `cad_distribuidor` | Um `cad_protesto` por cartório (`pro_id` = `iCodigo`), **sem e-mail**: preencher em Protestos antes de exportar. Participa do sorteio (`ativa_sc_titulos`) quem não é eventual (`sEventual <> "S"`). Um distribuidor só (`dis_id = "1"`), a própria empresa |
| Naturezas | `cad_tipostit` | Pela sigla; siglas que faltam são criadas com o próximo código, como faz o `RemessaImporter` |
| Apresentantes | `cad_apresenta` | `codigo` = `iCodigo`. `scodcompensacao` = `sCodCompensacao` quando preenchido, senão `iCodCompensacao` com 3 dígitos. `tipo` = `B` se `sBanco = S`, senão `E` |
| Apresentantes órfãos | `cad_apresenta` | Código usado nos títulos que não existe mais no SIAC: um apresentante recuperado (`codigo` e compensação `R<código>`), com o nome mais frequente nos títulos dele |
| Devedores | `cad_devedor` | Tipo 1/2/3 → `CGC`/`CPF`/`CI`; sem tipo, pelo tamanho do documento. CPF/CNPJ numérico sem pontuação e sem zeros à esquerda, como Fortaleza grava; CNPJ alfanumérico sem pontuação e em maiúsculas. Documento repetido: fica o cadastro mais recente. Endereço = endereço + complemento |
| Títulos | `cad_titulos` | Protocolo `<cartório><1><iCodigo com 8 dígitos>`; sem cartório (nunca distribuído ou irregular), o `iCodigo` cru, como um título pendente do app. Documento do próprio título (o do cadastro só quando o título não tem). `cod_apr` = compensação do apresentante. Cartório 0 (nunca distribuído) fica vazio. Sem a linha da remessa, o título foi digitado: `status = "G"` (avulso), como em Fortaleza |
| Devedores só do título | `cad_devedor` | Documento de título sem cadastro: criado com os dados do título |
| Remessas | `tblremessas` | Uma linha por título com `sRegistro`. Chave (apresentante, arquivo, sequencial) repetida: fica a primeira |
| Solidários | `tbldevedorsolidario` | Protocolo do título; os que apontam para título inexistente são descartados |
| Distribuição | `tbldistribuicao` | A grade de sorteio, como histórico, com `icoddistr = 1` |
| Sequence | `seq_protocolo` | Ajustada para o maior `iCodigo`, para as remessas importadas depois pelo app |

Textos têm os espaços do Access tirados e são cortados no tamanho da coluna; o relatório conta
os cortes por coluna. Antes da conversão, quatro colunas foram aumentadas para isso
(`docs/manutencao_dados.md`, 02/12/2026). Datas `30/12/1899` (a data vazia do Access) viram
nulas.

## O que fica só no staging

Por decisão de 02/12/2026, a situação depois da distribuição (pago, cancelado, devolvido,
sustado, baixa e suas datas e valores), os selos, o livro e a folha e as custas não são
convertidos. Continuam em `siac.tbltitulos`, com a linha inteira do SIAC, para consulta ou para
uma conversão futura.

## Conferência

Ao final, a contagem e a soma de `valor` por ano de recebimento são comparadas entre o staging e
`cad_titulos`, e o relatório lista os anos que não batem.
