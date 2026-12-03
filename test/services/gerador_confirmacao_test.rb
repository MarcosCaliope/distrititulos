require "test_helper"

class GeradorConfirmacaoTest < ActiveSupport::TestCase
  ARQUIVO = "B3990408.261".freeze
  DIA = Date.new(2026, 8, 4)

  test "SIAC: aceito com protocolo sem prefixo, solidário repete, não inserido volta rejeitado" do
    na_maracanau do
      criar_empresa("2307650")
      criar_remessa
      titulo(2, protocolo: "3100440200")
      resultado = travel_to(Time.zone.local(2026, 8, 5, 12)) { GeradorConfirmacao.new(nome_arquivo: ARQUIVO).call }

      assert resultado.success?, resultado.errors.inspect
      assert_equal "C3990408.261", resultado.nome
      linhas = resultado.conteudo.split("\r\n")
      assert_equal [ 600 ], linhas.map(&:bytesize).uniq
      assert_equal "SDTBFOCRT", linhas[0][52, 9]
      aceito = "03" + "0000440200" + " " + "04082026" + "0" * 10
      assert_equal [ aceito, aceito ], linhas[1, 2].map { |l| l[445, 31] }
      # Título 4: não inserido pela empresa, só em tblremessas.
      assert_equal "00" + "0" * 10 + "5" + "0" * 18, linhas[3][445, 31]
      assert_equal "0508202606", linhas[3][477, 10]
    end
  end

  test "Fortaleza: protocolo completo e data de recebimento" do
    na_maracanau do
      criar_empresa("2304400")
      criar_remessa
      titulo(2, protocolo: "3100440200", dat_rece: DIA - 1)
      linha = GeradorConfirmacao.new(nome_arquivo: ARQUIVO).call.conteudo.split("\r\n")[1]

      assert_equal "3100440200 03082026", linha[447, 19]
    end
  end

  test "recusa remessa com título a distribuir, sem título no banco ou inexistente" do
    na_maracanau do
      criar_empresa("2307650")
      assert_match "não encontrada", GeradorConfirmacao.new(nome_arquivo: ARQUIVO).call.errors.sole
      criar_remessa
      assert_match "não estão mais no banco", GeradorConfirmacao.new(nome_arquivo: ARQUIVO).call.errors.sole
      titulo(2, protocolo: "440200", cartorio: nil, dat_dist: nil)
      assert_match "ainda não foram distribuídos", GeradorConfirmacao.new(nome_arquivo: ARQUIVO).call.errors.sole
    end
  end

  private

  def na_maracanau(&)
    ApplicationRecord.connected_to(shard: :maracanau, &)
  end

  def criar_empresa(municipio)
    Empresa.create!(emp_id: "1", snome: "CARTÓRIO DE TESTE", scodmunicipio: municipio)
  end

  # Header, título aceito (2) com solidário (3), título rejeitado e não inserido (4) e trailer.
  def criar_remessa
    [ [ "0", " ", 0 ], [ "1", "1", 0 ], [ "1", "2", 0 ], [ "1", "1", 6 ], [ "9", " ", 0 ] ].each.with_index(1) do |(tipo, controle, irregularidade), isql|
      registro = "#{tipo}399".ljust(600)
      registro[296] = controle
      Remessa.create!(codapr: "399", snomearquivotexto: ARQUIVO, isql: isql, icodirreg: irregularidade, sregistro: registro, datarem: DIA)
    end
  end

  def titulo(isql, protocolo:, cartorio: "3", dat_rece: DIA, dat_dist: DIA)
    Titulo.insert_all!([ { protocolo: protocolo, tipo_doc: "CPF", cpf_cgc: "191", tipo_tit: "1", num_tit: "1", dat_rece: dat_rece,
                           dat_dist: dat_dist, valor: 1, cartorio: cartorio, cod_apr: "399", snomearquivotexto: ARQUIVO, isql: isql } ])
  end
end
