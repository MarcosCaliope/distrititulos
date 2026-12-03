require "test_helper"

# Distribuição com um distribuidor só, como nas empresas vindas do SIAC
# (Maracanaú): o sorteio escolhe só o cartório.
class DistribuicaoTitulosTest < ActiveSupport::TestCase
  RECEBIMENTO = Date.new(2026, 6, 16)

  setup do
    na_maracanau do
      Distribuidor.create!(dis_id: "1", dis_cartorio: "CARTÓRIO ALBUQUERQUE", participa_sorteio: true)
      %w[1 2 3].each { |id| Protesto.create!(pro_id: id, pro_cartorio: "#{id}º OFÍCIO", pro_email: "oficio#{id}@teste.local", ativa_sc_titulos: true) }
      Faixa.create!(tipo: "A", isequencial: 1, climiteinferior: 0.01, climitesuperior: 100)
      Faixa.create!(tipo: "B", isequencial: 2, climiteinferior: 100.01, climitesuperior: 9_999_999)
      (101..106).each { |n| criar_titulo(n.to_s, valor: 50) }
    end
  end

  test "com um distribuidor só, reparte os títulos entre os cartórios" do
    resultado = na_maracanau { DistribuicaoTitulos.new(dat_recebimento: RECEBIMENTO, dat_distribuicao: RECEBIMENTO).call }

    assert resultado.success?, resultado.errors.inspect
    assert_equal 6, resultado.titulos_distribuidos_count
    na_maracanau do
      titulos = Titulo.where(dat_rece: RECEBIMENTO).order(:protocolo)
      assert(titulos.all? { |t| t.protocolo.match?(/\A[123]100000\d{3}\z/) }, titulos.map(&:protocolo).inspect)
      assert(titulos.all? { |t| t.oficio == "1" && t.protocolo[0] == t.cartorio && t.dat_dist == RECEBIMENTO })
      # Round-robin por faixa: em cada volta de três, um título para cada cartório.
      assert_equal({ "1" => 2, "2" => 2, "3" => 2 }, titulos.unscope(:order).group(:cartorio).count)
      assert_equal 3, Distribuicao.where(dtdistribuicao: RECEBIMENTO, isequencial: 1).count
    end
  end

  test "desfazer devolve o protocolo cru e não corta o de título sem cartório" do
    na_maracanau do
      criar_titulo("555", valor: 10, dat_dist: RECEBIMENTO)
      DistribuicaoTitulos.new(dat_recebimento: RECEBIMENTO, dat_distribuicao: RECEBIMENTO).call

      resultado = DesfazerDistribuicao.new(dat_distribuicao: RECEBIMENTO).call

      assert_equal 7, resultado.titulos_count
      assert_equal %w[101 102 103 104 105 106 555], Titulo.order(:protocolo).pluck(:protocolo).sort
      assert Titulo.where(dat_dist: RECEBIMENTO).none?
    end
  end

  test "recusa sem cartório ativo" do
    na_maracanau do
      Protesto.update_all(ativa_sc_titulos: nil)
      resultado = DistribuicaoTitulos.new(dat_recebimento: RECEBIMENTO, dat_distribuicao: RECEBIMENTO).call

      assert_not resultado.success?
      assert_match "Nenhum cartório está ativo", resultado.errors.first
    end
  end

  private

  def na_maracanau(&)
    ApplicationRecord.connected_to(shard: :maracanau, &)
  end

  def criar_titulo(protocolo, valor:, dat_dist: nil)
    Titulo.insert_all!([ { protocolo: protocolo, tipo_doc: "CPF", cpf_cgc: "71080767215", num_tit: protocolo, dat_rece: RECEBIMENTO,
                           valor: valor, dat_dist: dat_dist, cod_apr: "399", status: " " } ])
  end
end
