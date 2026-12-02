require "test_helper"

module Gestao
  class EmpresasControllerTest < ActionDispatch::IntegrationTest
    test "só o master abre o cadastro de empresas" do
      sign_in usuarios(:sem_empresa)
      get gestao_empresas_path
      assert_redirected_to root_path

      sign_in usuarios(:master)
      get gestao_empresas_path
      assert_response :success
      assert_select "td", text: "Cartório Albuquerque (Maracanaú)"
    end

    test "o master edita a empresa" do
      sign_in usuarios(:master)
      patch gestao_empresa_path(gestao_empresas(:maracanau)), params: { gestao_empresa: { nome: "Maracanaú", ativa: "0" } }

      assert_redirected_to gestao_empresas_path
      empresa = gestao_empresas(:maracanau).reload
      assert_equal "Maracanaú", empresa.nome
      assert_not empresa.ativa?
    end

    test "não aceita shard que não está configurado" do
      sign_in usuarios(:master)
      post gestao_empresas_path, params: { gestao_empresa: { nome: "Itapipoca", shard: "itapipoca" } }

      assert_response :unprocessable_entity
    end

    test "usuário de empresa desativada não entra" do
      gestao_empresas(:maracanau).update!(ativa: false)
      post usuario_session_path, params: { usuario: { email: "maracanau@teste.local", password: "senha123" } }

      assert_redirected_to new_usuario_session_path
    end
  end
end
