require "test_helper"

# Remessa sintética (layout de 600 posições) importada na base de Maracanaú.
class RemessaImporterTest < ActiveSupport::TestCase
  ARQUIVO = "B3990112.261".freeze

  setup do
    na_maracanau do
      Apresentante.create!(codigo: "3", nome: "BANCO HSBC S/A", scodcompensacao: "399")
    end
  end

  test "fora de Fortaleza: praça da própria cidade, cod_apr pela compensação e CPF sem zeros à esquerda" do
    resultado = importar(cidade: "Maracanaú", municipio: "2307650")

    assert resultado.success?, resultado.log.last(3).inspect
    assert_equal 1, resultado.titulos_count
    assert_equal 0, resultado.titulos_rejeitados_count, resultado.log.grep(/Atenção/).inspect
    na_maracanau do
      titulo = Titulo.find_by!(snomearquivotexto: ARQUIVO)
      assert_equal "399", titulo.cod_apr
      assert_equal [ "CPF", "191" ], [ titulo.tipo_doc, titulo.cpf_cgc ]
      assert Devedor.exists?(tipo_doc: "CPF", cpf_cgc: "191")
      # A exportação acha a linha original pela chave (cod_apr, arquivo, sequencial) do título.
      assert_equal [ "399" ], Remessa.where(snomearquivotexto: ARQUIVO).distinct.pluck(:codapr)
      assert Remessa.exists?(codapr: titulo.cod_apr, snomearquivotexto: ARQUIVO, isql: titulo.isql)
    end
  end

  test "em Fortaleza: praça de outra cidade marca irregular e cod_apr é o código do apresentante" do
    resultado = importar(cidade: "Fortaleza", municipio: "2304400")

    assert resultado.success?
    assert_equal 1, resultado.titulos_rejeitados_count
    na_maracanau do
      titulo = Titulo.find_by!(snomearquivotexto: ARQUIVO)
      assert_equal [ "*", 15 ], [ titulo.tipo_tit, titulo.icodirregularidade ]
      assert_equal "3", titulo.cod_apr
      assert_equal [ "3" ], Remessa.where(snomearquivotexto: ARQUIVO).distinct.pluck(:codapr)
    end
  end

  private

  def na_maracanau(&)
    ApplicationRecord.connected_to(shard: :maracanau, &)
  end

  def importar(cidade:, municipio:)
    na_maracanau do
      Empresa.create!(emp_id: "1", snome: "CARTÓRIO DE TESTE", scidade: cidade, scodmunicipio: municipio)
      RemessaImporter.new(filename: ARQUIVO, content: remessa).call
    end
  end

  def remessa
    header = linha("0", "399", { 5 => "BANCO HSBC S/A", 72 => "0001", 76 => "0000", 80 => "0001", 597 => "0001" })
    titulo = linha("1", "399", {
      20 => "CEDENTE LTDA", 65 => "SACADOR LTDA", 110 => "11222333000181", 214 => "DM", 217 => "123",
      228 => "01012026", 236 => "01022026", 247 => "00000000010000", 275 => "MARACANAU", 297 => "1",
      298 => "FULANO DE TAL", 343 => "002", 346 => "00000000000191", 371 => "RUA A 123", 416 => "61900000",
      424 => "MARACANAU", 444 => "CE", 597 => "0002"
    })
    trailer = linha("9", "399", { 53 => "00003", 597 => "0003" })
    [ header, titulo, trailer ].join("\r\n") + "\r\n"
  end

  # Monta uma linha de 600 posições, com cada valor na sua posição (1-based).
  def linha(tipo, portador, campos)
    texto = " " * 600
    texto[0] = tipo
    texto[1, 3] = portador
    campos.each { |posicao, valor| texto[posicao - 1, valor.length] = valor }
    texto
  end
end
