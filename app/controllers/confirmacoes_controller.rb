# Arquivo de confirmação das remessas importadas (GeradorConfirmacao): lista os arquivos
# importados numa data e baixa a confirmação de um deles.
class ConfirmacoesController < ApplicationController
  def new
    @data = Date.iso8601(params[:data].to_s)
  rescue Date::Error
    @data = Date.current
  ensure
    @arquivos = Remessa.where(datarem: @data).distinct.pluck(:snomearquivotexto).map(&:strip).uniq.sort
  end

  def create
    resultado = GeradorConfirmacao.new(nome_arquivo: params[:nome_arquivo]).call

    if resultado.success?
      send_data resultado.conteudo, filename: resultado.nome, type: "text/plain"
    else
      redirect_to new_confirmacao_path(data: params[:data]), alert: resultado.errors.join(" ")
    end
  end
end
