# Empresas atendidas pelo app (base de gestão), só do master
# (Permissao::SO_MASTER). Cada empresa aponta para um shard já configurado em
# ApplicationRecord::SHARDS; criar a base em si é um comando
# (`bin/rails empresas:criar_base SHARD=...`). Não há exclusão: uma empresa sai
# de uso desativada, e seus usuários deixam de entrar.
module Gestao
  class EmpresasController < ApplicationController
    before_action :set_empresa, only: %i[edit update]

    def index
      @empresas = Gestao::Empresa.order(:nome)
    end

    def new
      @empresa = Gestao::Empresa.new
    end

    def create
      @empresa = Gestao::Empresa.new(empresa_params)
      if @empresa.save
        redirect_to gestao_empresas_path, notice: "Empresa criada."
      else
        render :new, status: :unprocessable_entity
      end
    end

    def edit
    end

    def update
      if @empresa.update(empresa_params)
        redirect_to gestao_empresas_path, notice: "Empresa atualizada."
      else
        render :edit, status: :unprocessable_entity
      end
    end

    private

    def set_empresa
      @empresa = Gestao::Empresa.find(params[:id])
    end

    def empresa_params
      params.require(:gestao_empresa).permit(:nome, :shard, :ativa, :arquivo_mdb)
    end
  end
end
