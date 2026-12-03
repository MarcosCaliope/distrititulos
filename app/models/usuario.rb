# Usuário do app, na base de gestão, no mesmo modelo do app Agetur:
# - master: acessa qualquer empresa e qualquer tela, inclusive o cadastro de
#   usuários (Permissao::SO_MASTER);
# - todas_empresas: escolhe a empresa no topo da tela; senão trabalha só na
#   empresa_id, e sem empresa não vê dados;
# - permissoes: as rotas ("controller#action") que pode abrir, ou todas com
#   acesso_total. Sem nenhuma, só a página inicial.
# Não é :registerable (quem cria usuários é o master) nem :recoverable (o
# master troca a senha no cadastro).
class Usuario < GestaoRecord
  devise :database_authenticatable, :rememberable, :validatable

  belongs_to :empresa, class_name: "Gestao::Empresa", optional: true

  TODAS_EMPRESAS = "todas".freeze

  validates :nome, presence: true

  before_validation :limpar_permissoes

  def pode?(controller, action)
    return true if master?
    return false if Permissao::SO_MASTER.include?(controller)

    acesso_total? || permissoes.include?(Permissao.chave(controller, action))
  end

  # Quem escolhe a empresa no topo da tela.
  def escolhe_empresa?
    master? || todas_empresas?
  end

  # As empresas em que pode trabalhar.
  def empresas_permitidas
    escolhe_empresa? ? Gestao::Empresa.ativas : Gestao::Empresa.ativas.where(id: empresa_id)
  end

  # O Devise confere isto no login e a cada requisição: usuário inativo, ou
  # preso a uma empresa desativada, não entra (e é desconectado).
  def active_for_authentication?
    super && ativo? && (escolhe_empresa? || empresa.nil? || empresa.ativa?)
  end

  def inactive_message
    ativo? ? :empresa_inativa : :usuario_inativo
  end

  # O único campo "Empresa" do formulário: vazio, TODAS_EMPRESAS ou um id.
  def acesso_empresa
    todas_empresas? ? TODAS_EMPRESAS : empresa_id
  end

  def acesso_empresa=(valor)
    self.todas_empresas = valor.to_s == TODAS_EMPRESAS
    self.empresa_id = todas_empresas? ? nil : valor.presence
  end

  private

  # Tira o vazio que o formulário manda e rotas que não existem mais.
  def limpar_permissoes
    self.permissoes = permissoes.to_a.compact_blank & Permissao.chaves
  end
end
