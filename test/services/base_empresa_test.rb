require "test_helper"

class BaseEmpresaTest < ActiveSupport::TestCase
  test "recusa a base padrão (Fortaleza)" do
    erro = assert_raises(BaseEmpresa::Erro) { BaseEmpresa.new(:fortaleza, saida: nil) }
    assert_match "base padrão", erro.message
  end

  test "recusa shard que não está configurado" do
    assert_raises(BaseEmpresa::Erro) { BaseEmpresa.new(:itapipoca, saida: nil) }
  end

  test "nunca recarrega o schema numa base que já tem as tabelas do app" do
    erro = assert_raises(BaseEmpresa::Erro) { BaseEmpresa.new(:maracanau, saida: nil).criar }
    assert_match "já existe", erro.message
  end

  test "copia os cadastros de referência só para tabelas vazias" do
    ApplicationRecord.connected_to(shard: :fortaleza) { Feriado.create!(dtferiado: Date.new(2026, 12, 25), sdescricao: "Natal") }

    BaseEmpresa.new(:maracanau, saida: nil).copiar_referencias
    assert_equal [ "Natal" ], ApplicationRecord.connected_to(shard: :maracanau) { Feriado.pluck(:sdescricao) }

    ApplicationRecord.connected_to(shard: :fortaleza) { Feriado.create!(dtferiado: Date.new(2026, 1, 1), sdescricao: "Ano novo") }
    BaseEmpresa.new(:maracanau, saida: nil).copiar_referencias
    assert_equal [ "Natal" ], ApplicationRecord.connected_to(shard: :maracanau) { Feriado.pluck(:sdescricao) }
  end
end
