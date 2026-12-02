# Cadastro de usuários, só do master (Permissao::SO_MASTER). Senha em branco
# na edição mantém a atual.
class UsuariosController < ApplicationController
  before_action :set_usuario, only: %i[edit update destroy]

  def index
    @usuarios = Usuario.includes(:empresa).order(:nome)
  end

  def new
    @usuario = Usuario.new(copiar_de)
  end

  def create
    @usuario = Usuario.new(usuario_params)
    if @usuario.save
      redirect_to usuarios_path, notice: "Usuário criado."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    dados = usuario_params
    dados = dados.except(:password, :password_confirmation) if dados[:password].blank?
    # O master não tira o próprio acesso (ficaria sem a tela de usuários).
    dados = dados.merge(master: true, ativo: true) if @usuario == current_usuario
    if @usuario.update(dados)
      redirect_to usuarios_path, notice: "Usuário atualizado."
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def destroy
    if @usuario == current_usuario
      redirect_to usuarios_path, alert: "Você não pode excluir o próprio usuário."
    else
      @usuario.destroy
      redirect_to usuarios_path, notice: "Usuário excluído."
    end
  end

  private

  def set_usuario
    @usuario = Usuario.find(params[:id])
  end

  # "Copiar": começa um usuário novo com a empresa e as rotas de outro.
  def copiar_de
    origem = Usuario.find_by(id: params[:copiar])
    return {} unless origem

    origem.attributes.slice("empresa_id", "todas_empresas", "acesso_total", "permissoes")
  end

  def usuario_params
    params.require(:usuario).permit(:nome, :email, :password, :password_confirmation, :acesso_empresa,
                                    :master, :acesso_total, :ativo, permissoes: [])
  end
end
