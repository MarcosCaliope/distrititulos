# Confirmação de remessa

Tela `/confirmacoes/new`: lista as remessas importadas numa data e baixa, pelo navegador, o arquivo
que devolve ao banco a decisão de cada linha (`B0671111.261` → `C0671111.261`). Portado de
`frmExpArquivoConfirmacao.frm`, o de Fortaleza e o do SIAC, em `GeradorConfirmacao`.

O arquivo sai das linhas originais em `tblremessas`, então devolve também os títulos que a empresa
não insere (`cad_empresa.binseretitulorejeitado` desligada). Exige os títulos aceitos já
distribuídos. Títulos convertidos do SIAC não têm header e trailer em `tblremessas`, e para eles não
há como gerar.

| Posição | Aceito | Rejeitado |
| --- | --- | --- |
| Header, 53–61 | `SDTBFOCRT` | |
| 446–447, cartório | Código do cartório | `00` |
| 448–457, protocolo | Fortaleza: completo. SIAC: sem o prefixo de cartório e distribuidor | Zeros |
| 458, ocorrência | Em branco | `5` |
| 459–466, data do protocolo | Fortaleza: recebimento. SIAC: distribuição | Zeros |
| 478–485, data da ocorrência | Zeros | Data da geração |
| 486–487, irregularidade | Em branco | Código |
| 508–517, custas | Fortaleza: custa padrão, ou a do banco com falência `P`/`A`. SIAC: zero, ou o valor da distribuição com `P`/`A` | Zeros |

O devedor solidário repete a decisão do título principal.

## Conferência com arquivos reais (03/12/2026)

A remessa foi importada pelo app e recebeu o cartório e o protocolo do arquivo real (o sorteio é
aleatório), tudo numa transação desfeita. `C0670606.251` e `C2152305.25A` (Maracanaú) saíram
idênticos byte a byte. Nos demais, só diferem linhas em que o app e o legado decidem diferente:

- **Fortaleza, `C0671111.261`:** 32 de 2.925 linhas. São 16 títulos e seus solidários, que o legado
  rejeita por causa do endereço do solidário (ver `docs/importacao_remessas.md`).
- **Maracanaú:** 8 títulos com endereço sem número, que o SIAC aceita e o app rejeita, e 1 com código
  `50` no SIAC e `06` no app. O `50` é o código que o SIAC usa quando o título não está no banco e
  nenhuma crítica explica por quê. As críticas do SIAC ainda não foram portadas.
