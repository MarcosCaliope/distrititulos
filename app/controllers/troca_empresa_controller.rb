# A empresa em que o master, ou quem tem todas_empresas, trabalha: escolhida
# no topo da tela e guardada na sessão. Não é uma tela, por isso fica fora das
# permissões por rota (Permissao::LIVRES).
class TrocaEmpresaController < ApplicationController
  def update
    unless escolhe_empresa?
      redirect_to root_path, alert: "Seu cadastro não permite trocar de empresa."
      return
    end

    empresa = current_usuario.empresas_permitidas.find(params[:empresa_id])
    session[:empresa_id] = empresa.id
    redirect_to root_path, notice: "Trabalhando agora na empresa #{empresa.nome}."
  end
end
