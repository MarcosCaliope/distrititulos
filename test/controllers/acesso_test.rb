require "test_helper"

# Login, permissões por rota e empresa da requisição (ApplicationController).
class AcessoTest < ActionDispatch::IntegrationTest
  test "sem login, manda para a tela de entrar" do
    get feriados_path

    assert_redirected_to new_usuario_session_path
  end

  test "entra com e-mail e senha" do
    post usuario_session_path, params: { usuario: { email: "operador@teste.local", password: "senha123" } }

    assert_redirected_to root_path
    follow_redirect!
    assert_select "nav", text: /Operador/
  end

  test "usuário inativo não entra" do
    post usuario_session_path, params: { usuario: { email: "inativo@teste.local", password: "senha123" } }

    assert_redirected_to new_usuario_session_path
    follow_redirect!
    assert_match "desativado", response.body
  end

  test "abre a rota marcada no cadastro" do
    sign_in usuarios(:operador)
    get feriados_path

    assert_response :success
  end

  test "não abre rota que não está no cadastro" do
    sign_in usuarios(:operador)
    get new_feriado_path

    assert_redirected_to root_path
    assert_equal "Seu cadastro não tem acesso a esta página.", flash[:alert]
  end

  test "o menu esconde as telas que o usuário não pode abrir" do
    sign_in usuarios(:operador)
    get root_path

    assert_select "nav a", text: "Feriados"
    assert_select "nav a", text: "Títulos", count: 0
    assert_select "nav a", text: "Usuários", count: 0
  end

  test "só o master abre o cadastro de usuários" do
    sign_in usuarios(:sem_empresa)
    get usuarios_path
    assert_redirected_to root_path

    sign_in usuarios(:master)
    get usuarios_path
    assert_response :success
  end

  test "usuário sem empresa só vê a página inicial" do
    sign_in usuarios(:sem_empresa)
    get feriados_path

    assert_redirected_to root_path
    assert_match "nenhuma empresa", flash[:alert]
  end

  test "quem não escolhe empresa não pode trocar" do
    sign_in usuarios(:operador)
    patch trocar_empresa_path, params: { empresa_id: gestao_empresas(:fortaleza).id }

    assert_equal "Seu cadastro não permite trocar de empresa.", flash[:alert]
  end

  test "o master troca de empresa" do
    sign_in usuarios(:master)
    patch trocar_empresa_path, params: { empresa_id: gestao_empresas(:fortaleza).id }

    assert_match "Central de Fortaleza", flash[:notice]
  end

  test "o master cria um usuário com rotas" do
    sign_in usuarios(:master)
    post usuarios_path, params: { usuario: { nome: "Novo", email: "novo@teste.local", password: "senha123",
                                             password_confirmation: "senha123", acesso_empresa: gestao_empresas(:fortaleza).id,
                                             ativo: "1", permissoes: [ "", "titulos#index", "rota#inexistente" ] } }

    assert_redirected_to usuarios_path
    novo = Usuario.find_by!(email: "novo@teste.local")
    assert_equal [ "titulos#index" ], novo.permissoes
    assert_equal gestao_empresas(:fortaleza), novo.empresa
  end

  test "troca a própria senha" do
    sign_in usuarios(:operador)
    patch minha_senha_path, params: { usuario: { current_password: "senha123", password: "outra123", password_confirmation: "outra123" } }

    assert_redirected_to root_path
    assert usuarios(:operador).reload.valid_password?("outra123")
  end
end
