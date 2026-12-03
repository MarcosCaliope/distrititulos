require "test_helper"

class UsuarioTest < ActiveSupport::TestCase
  test "o master pode tudo, inclusive o cadastro de usuários" do
    assert usuarios(:master).pode?("titulos", "destroy")
    assert usuarios(:master).pode?("usuarios", "index")
  end

  test "acesso_total libera as telas, menos as do master" do
    assert usuarios(:sem_empresa).pode?("titulos", "destroy")
    assert_not usuarios(:sem_empresa).pode?("usuarios", "index")
  end

  test "sem acesso_total, só as rotas marcadas; new usa a chave de create" do
    usuario = usuarios(:operador)
    assert usuario.pode?("feriados", "index")
    assert_not usuario.pode?("feriados", "new")

    usuario.update!(permissoes: [ "feriados#create" ])
    assert usuario.pode?("feriados", "new")
  end

  test "o campo Empresa do formulário" do
    usuario = Usuario.new(acesso_empresa: Usuario::TODAS_EMPRESAS)
    assert usuario.todas_empresas?
    assert_nil usuario.empresa_id

    usuario.acesso_empresa = gestao_empresas(:fortaleza).id
    assert_not usuario.todas_empresas?
    assert_equal gestao_empresas(:fortaleza).id, usuario.empresa_id
  end

  test "empresa precisa ter um shard configurado" do
    empresa = Gestao::Empresa.new(nome: "Sem base", shard: "inexistente")

    assert_not empresa.valid?
    assert empresa.errors.of_kind?(:shard, :inclusion)
  end
end
