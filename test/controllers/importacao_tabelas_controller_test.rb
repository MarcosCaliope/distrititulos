require "test_helper"

class ImportacaoTabelasControllerTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup { sign_in usuarios(:master) }

  test "formulário lista as tabelas da central" do
    get new_importacao_tabela_path

    assert_response :success
    assert_select "select#tabela option", text: /tblferiados/
  end

  test "origem SIAC com arquivo fora do diretório permitido mostra o erro" do
    get new_importacao_tabela_path, params: { origem: "mdb", caminho: "/etc/passwd.mdb" }

    assert_response :success
    assert_select ".alert-danger"
  end

  test "não importa tabela que não está na lista" do
    post importacao_tabelas_path, params: { origem: "central", tabela: "pg_authid" }

    assert_response :unprocessable_entity
  end

  test "enfileira a importação e redireciona para o progresso" do
    assert_enqueued_with(job: ImportacaoTabelaJob) do
      post importacao_tabelas_path, params: { origem: "central", tabela: "tblferiados" }
    end

    assert_redirected_to %r{/importacao_tabelas/[0-9a-f-]{36}\z}
  end
end
