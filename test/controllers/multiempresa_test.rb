require "test_helper"

# Cada empresa na sua base: a requisição, os jobs e as importações rodam no
# shard da empresa do usuário (fase 2: Fortaleza e Maracanaú).
class MultiempresaTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    ApplicationRecord.connected_to(shard: :fortaleza) { Feriado.create!(dtferiado: Date.new(2026, 4, 13), sdescricao: "Aniversário de Fortaleza") }
    ApplicationRecord.connected_to(shard: :maracanau) { Feriado.create!(dtferiado: Date.new(2026, 1, 4), sdescricao: "Aniversário de Maracanaú") }
  end

  test "o usuário de Maracanaú vê os dados da base de Maracanaú" do
    sign_in usuarios(:maracanau)
    get feriados_path

    assert_response :success
    assert_match "Aniversário de Maracanaú", response.body
    assert_no_match "Aniversário de Fortaleza", response.body
  end

  test "o master troca de empresa e passa a ver a outra base" do
    sign_in usuarios(:master)
    get feriados_path
    assert_match "Aniversário de Fortaleza", response.body

    patch trocar_empresa_path, params: { empresa_id: gestao_empresas(:maracanau).id }
    get feriados_path
    assert_match "Aniversário de Maracanaú", response.body
    assert_no_match "Aniversário de Fortaleza", response.body
  end

  test "gravar numa empresa não grava na outra" do
    sign_in usuarios(:maracanau)
    post feriados_path, params: { feriado: { dtferiado: "2026-08-15", sdescricao: "Nossa Senhora da Assunção" } }

    assert ApplicationRecord.connected_to(shard: :maracanau) { Feriado.exists?(Date.new(2026, 8, 15)) }
    assert_not ApplicationRecord.connected_to(shard: :fortaleza) { Feriado.exists?(Date.new(2026, 8, 15)) }
  end

  test "a importação da central só aparece para Fortaleza" do
    sign_in usuarios(:maracanau)
    get new_importacao_tabela_path

    assert_select "select#origem option[value=central]", count: 0
    assert_select "input#caminho[value=?]", gestao_empresas(:maracanau).arquivo_mdb

    post importacao_tabelas_path, params: { origem: "central", tabela: "tblferiados" }
    assert_response :unprocessable_entity
  end

  test "o importador da central recusa outra base que não a de Fortaleza" do
    erro = assert_raises(ImportadorCentral::Erro) do
      ApplicationRecord.connected_to(shard: :maracanau) { ImportadorCentral.new(tabela: "tblferiados").call }
    end
    assert_match "só vale para a base de Fortaleza", erro.message
  end

  test "o job enfileirado numa empresa roda na base dela" do
    sign_in usuarios(:maracanau)
    caminho = gestao_empresas(:maracanau).arquivo_mdb
    assert_enqueued_with(job: ImportacaoTabelaJob) do
      ApplicationRecord.connected_to(shard: :maracanau) { ImportacaoTabelaJob.perform_later("id", "mdb", "tblTitulos", caminho) }
    end

    assert_equal "maracanau", enqueued_jobs.last["shard"]
  end
end
