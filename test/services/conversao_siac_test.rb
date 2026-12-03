require "test_helper"

# Monta um staging siac.* pequeno na base de teste de Maracanaú e converte.
class ConversaoSiacTest < ActiveSupport::TestCase
  ARQUIVO = "/mnt/d/SIAC/Distribuicao/Dados/distrititulos.mdb".freeze
  REGISTRO = ("1" + "X" * 599).freeze

  setup do
    na_maracanau do
      criar_staging("tblempresa", %w[snomeempresa sfantasia scodmunicipio inooficio slivro],
                    [ [ "CARTÓRIO ALBUQUERQUE", "ALBUQUERQUE", "2307650", "1", "21" ] ])
      criar_staging("tblcartorios", %w[icodigo snome soficial sfone seventual],
                    [ [ "1", "1º OFICIO DE NOTAS   ", "Gerardo", "(085)_297-2089", "N" ], [ "2", "2º OFICIO", "Ana", nil, "S" ] ])
      criar_staging("tblnaturezas", %w[icodigo sdescricao sabreviacao], [ [ "95", "CONTRATO DE LOCAÇÃO", "CLC" ] ])
      criar_staging("tblapresentantes", %w[icodigo snome icodcompensacao scodcompensacao sbanco bdistelet spermitedevedoroutrapraca],
                    [ [ "3", "BANCO HSBC S/A                ", "399", nil, "S", "1", "N" ],
                      [ "7", "ATHENA ASSESSORIA E COBRANCA LTDA ME", "0", "ATH", "N", "0", "S" ] ])
      criar_staging("tbldevedores", %w[icodigo snome icodtipodocumento snumdocumento sendereco scomplemento],
                    [ [ "1", "ANTIGO", "2", "00071080767215", "RUA A", nil ],
                      [ "2", "ANTONIO PRADO", "2", "71080767215", "RUA QUINZE DE NOVEMBRO, 1011", "APTO 2" ],
                      [ "3", "EMPRESA SEM TIPO", "-1", "26769171000173", "RUA 20", nil ] ])
      criar_staging("tbltitulos", %w[icodigo icodapresentante icodnatureza dtvencimento dtrecebimento cvalor icodtipodocumento
                                     snumdocumento snumtitulo dtdistribuicao icodcartorio icoddevedor snomeapresentante snomedevedor
                                     snomearquivotexto isqlarquivo sregistro icodirregularridade dtemissao scep],
                    [ [ "10", "3", "95", "2026-02-13 00:00:00", "2026-08-07 00:00:00", "63.0000", "2", "71080767215", "639", "2026-08-07 00:00:00", "1", "2", nil, "ANTONIO DE AGUIAR PRADO", "B0012607.241", "0002", REGISTRO, "0", "1899-12-30 00:00:00", "61.905-330" ],
                      [ "11", "2", "95", nil, "1999-03-01 00:00:00", "10.5000", "1", "", "A1", nil, "0", "3", "CAIXA", nil, nil, nil, nil, "0", nil, nil ],
                      [ "12", "7", "95", nil, "2026-08-08 00:00:00", "100.0000", "2", "71080767215", "77", "2026-08-08 00:00:00", "2", "2", nil, nil, "B0012607.241", "0002", REGISTRO, "0", nil, nil ],
                      [ "13", "3", "95", nil, "2026-08-08 00:00:00", "5.0000", "2", "71080767215", "78", "2026-08-08 00:00:00", "2", "2", nil, nil, "B0012607.241", "0002", REGISTRO, "0", nil, "619000000" ] ])
      criar_staging("tbldevsolidarios", %w[iprotocolo icoddevedor snumdocumento snumtitulo isql sregistro],
                    [ [ "10", "3", "26769171000173", "639", "0003", REGISTRO ], [ "99", "3", "26769171000173", "1", "0001", REGISTRO ] ])
      criar_staging("tbldistribuicao", %w[dtdistribuicao icodcartorio isequencial climiteinferior climitesuperior iqtdetitulos blivre],
                    [ [ "2026-08-07 00:00:00", "1", "1", "0.0100", "14.2000", "3", "0" ] ])
    end
  end

  test "converte o staging para as tabelas do app" do
    relatorio = na_maracanau { ConversaoSiac.new(arquivo: ARQUIVO, saida: nil).call }

    na_maracanau do
      assert_equal "CARTÓRIO ALBUQUERQUE", Empresa.take.snome
      assert_equal "2307650", Empresa.take.scodmunicipio
      assert_equal [ "1", "2" ], Protesto.order(:pro_id).pluck(:pro_id)
      assert_equal "1º OFICIO DE NOTAS", Protesto.find("1").pro_cartorio
      assert_equal "", Protesto.find("1").pro_email
      assert Protesto.find("1").ativa_sc_titulos
      assert_not Protesto.find("2").ativa_sc_titulos, "cartório eventual não participa do sorteio"

      # Código de compensação: o alfanumérico quando existe, senão o numérico com 3 dígitos.
      assert_equal "399", Apresentante.find("3").scodcompensacao
      assert_equal "ATH", Apresentante.find("7").scodcompensacao
      assert_equal "B", Apresentante.find("3").tipo
      assert_equal "ATHENA ASSESSORIA E COBRANCA LTDA ME", Apresentante.find("7").nome

      # Apresentante 2 não existe mais no SIAC: recuperado com o nome do título.
      recuperado = Apresentante.find("R2")
      assert_equal "CAIXA", recuperado.nome
      assert_equal 1, relatorio[:apresentantes_recuperados]

      # Protocolo <cartório><distribuidor 1><código com 8 dígitos>; cod_apr = compensação.
      titulo = Titulo.find("1100000010")
      assert_equal "399", titulo.cod_apr
      assert_equal "CPF", titulo.tipo_doc
      assert_equal "71080767215", titulo.cpf_cgc
      assert_equal "1", titulo.cartorio
      assert_equal " ", titulo.status
      assert_nil titulo.dat_emissao
      assert_equal "61905330", titulo.scepdevedor
      assert_equal "61900000", Titulo.find("2100000013").scepdevedor
      assert_equal "ATH", Titulo.find("2100000012").cod_apr

      # Nunca distribuído (cartório 0): protocolo cru, como um pendente do app.
      # Sem a linha da remessa: avulso. Sem documento no título: o do cadastro.
      avulso = Titulo.find("11")
      assert_nil avulso.cartorio
      assert_equal "G", avulso.status
      assert_equal "R2", avulso.cod_apr
      assert_equal [ "CGC", "26769171000173" ], [ avulso.tipo_doc, avulso.cpf_cgc ]

      # Devedor repetido pelo documento: fica o cadastro mais recente.
      assert_equal "ANTONIO PRADO", Devedor.find_by(tipo_doc: "CPF", cpf_cgc: "71080767215").nome
      assert_equal "RUA QUINZE DE NOVEMBRO, 1011 APTO 2", Devedor.find_by(tipo_doc: "CPF", cpf_cgc: "71080767215").endereco

      # Uma remessa por título de arquivo, pela chave (apresentante, arquivo, sequencial):
      # os títulos 10 e 13 repetem a chave e fica o primeiro; o 12 é de outro apresentante.
      assert_equal [ [ "399", 2 ], [ "ATH", 2 ] ], Remessa.order(:codapr).pluck(:codapr, :isql)
      assert_equal 1, relatorio[:remessas_repetidas]

      assert_equal [ "1100000010" ], DevedorSolidario.pluck(:protocolo)
      assert_equal 1, relatorio[:solidarios_sem_titulo]
      assert_equal 1, ApplicationRecord.connection.select_value("SELECT count(*) FROM tbldistribuicao")
      assert_equal 13, ApplicationRecord.connection.select_value("SELECT last_value FROM seq_protocolo")
      assert_empty relatorio[:conferencia][:diferencas]
    end
  end

  test "não roda na base de Fortaleza" do
    erro = assert_raises(ConversaoSiac::Erro) { ConversaoSiac.new(arquivo: ARQUIVO, saida: nil).call }
    assert_match "Fortaleza", erro.message
  end

  test "não converte de novo sem refazer, e refazer substitui a conversão anterior" do
    na_maracanau { ConversaoSiac.new(arquivo: ARQUIVO, saida: nil).call }

    erro = assert_raises(ConversaoSiac::Erro) { na_maracanau { ConversaoSiac.new(arquivo: ARQUIVO, saida: nil).call } }
    assert_match "já tem títulos", erro.message

    na_maracanau { ConversaoSiac.new(arquivo: ARQUIVO, refazer: true, saida: nil).call }
    assert_equal 4, na_maracanau { Titulo.count }
  end

  test "exige o staging do arquivo" do
    erro = assert_raises(ConversaoSiac::Erro) { na_maracanau { ConversaoSiac.new(arquivo: "/outro.mdb", saida: nil).call } }
    assert_match "Não há staging", erro.message
  end

  private

  def na_maracanau(&)
    ApplicationRecord.connected_to(shard: :maracanau, &)
  end

  def criar_staging(tabela, colunas, linhas)
    c = ApplicationRecord.connection
    c.execute("CREATE SCHEMA IF NOT EXISTS siac")
    c.execute("CREATE TABLE siac.#{tabela} (arquivo_origem text NOT NULL, importado_em timestamp DEFAULT now(), #{colunas.map { |col| "#{col} text" }.join(', ')})")
    linhas.each do |linha|
      valores = ([ ARQUIVO ] + linha).map { |v| c.quote(v) }.join(", ")
      c.execute("INSERT INTO siac.#{tabela} (arquivo_origem, #{colunas.join(', ')}) VALUES (#{valores})")
    end
  end
end
