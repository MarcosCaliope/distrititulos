class ApplicationController < ActionController::Base
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  # Toda página exige login, menos as do próprio Devise.
  before_action :authenticate_usuario!, unless: :devise_controller?
  # Qual empresa a requisição atende. Depois do login (e da checagem de CSRF):
  # buscar a conta numa requisição de login faz o Devise trocar o token.
  before_action :definir_empresa, unless: :devise_controller?
  # O usuário só abre as rotas marcadas no seu cadastro (Permissao); o master
  # abre todas. Os controllers de Permissao::LIVRES pulam esta checagem.
  before_action :verificar_permissao!, unless: :devise_controller?
  before_action :exigir_empresa!, unless: :devise_controller?
  # Roda a ação dentro da base da empresa (ApplicationRecord::SHARDS).
  around_action :na_empresa

  helper_method :pode_acessar?, :empresa_atual, :escolhe_empresa?

  private

  # O master, ou quem tem todas_empresas, trabalha na empresa escolhida no topo
  # (session[:empresa_id]), senão na de Fortaleza (o shard padrão), senão na
  # primeira. Os demais, só na própria.
  def definir_empresa
    Current.usuario = current_usuario
    empresas = current_usuario.empresas_permitidas
    Current.empresa = empresas.find_by(id: session[:empresa_id]) ||
                      empresas.find_by(shard: ApplicationRecord.default_shard.to_s) ||
                      empresas.first
  end

  def na_empresa(&)
    empresa = Current.empresa
    return yield unless empresa

    ApplicationRecord.connected_to(shard: empresa.shard_sym, &)
  end

  # Sem empresa não há base para ler: só a página inicial e as telas livres.
  def exigir_empresa!
    return if Current.empresa || Permissao.livres.any? { |livre| self.class <= livre }

    redirect_to root_path, alert: "Seu cadastro não está ligado a nenhuma empresa ativa."
  end

  def empresa_atual
    Current.empresa
  end

  def escolhe_empresa?
    usuario_signed_in? && current_usuario.escolhe_empresa?
  end

  def pode_acessar?(controller, action = "index")
    usuario_signed_in? && current_usuario.pode?(controller.to_s, action.to_s)
  end

  def verificar_permissao!
    return if Permissao.livres.any? { |livre| self.class <= livre }
    return if pode_acessar?(controller_path, action_name)

    respond_to do |format|
      format.html { redirect_to root_path, alert: "Seu cadastro não tem acesso a esta página." }
      format.any { head :forbidden }
    end
  end
end
