# "Minha senha": o usuário logado troca a própria senha, confirmando a atual.
# Todo usuário pode, por isso fica fora das permissões por rota
# (Permissao::LIVRES).
class SenhasController < ApplicationController
  def edit
    @usuario = current_usuario
  end

  def update
    @usuario = current_usuario
    if @usuario.update_with_password(params.require(:usuario).permit(:current_password, :password, :password_confirmation))
      # Trocar a senha renova a sessão; mantém este login.
      bypass_sign_in @usuario
      redirect_to root_path, notice: "Senha alterada."
    else
      render :edit, status: :unprocessable_entity
    end
  end
end
