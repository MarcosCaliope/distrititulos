# Formulário para importar uma tabela de uma das duas bases legadas:
# - central: a base Postgres do VB6, trazendo só os registros que faltam aqui
#   (ImportadorCentral);
# - mdb: um arquivo Access do SIAC Distribuição, copiado como está para o
#   schema de staging `siac` (ImportadorMdb).
# A importação roda em segundo plano (ImportacaoTabelaJob). Ver
# docs/importacao_tabelas.md.
class ImportacaoTabelasController < ApplicationController
  ORIGENS = {
    "central" => "Base central (PostgreSQL do VB6)",
    "mdb" => "SIAC Distribuição (arquivo .mdb)"
  }.freeze

  helper_method :origens

  def new
    carregar_parametros
    carregar_tabelas
  end

  def create
    carregar_parametros
    carregar_tabelas

    unless @tabelas.any? { |t| t[:nome] == @tabela }
      flash.now[:alert] = @erro || "Escolha uma tabela da lista."
      render :new, status: :unprocessable_entity
      return
    end

    id = ImportacaoTabelaProgress.build_id
    ImportacaoTabelaJob.perform_later(id, @origem, @tabela, @origem == "mdb" ? @caminho_real : nil)
    redirect_to importacao_tabela_path(id)
  end

  def show
    @progresso = ImportacaoTabelaProgress.new(params[:id])
    @state = @progresso.state
  end

  private

  # A central só para Fortaleza (ImportadorCentral.disponivel?); o .mdb para
  # qualquer empresa, gravado no staging da base dela.
  def origens
    ImportadorCentral.disponivel? ? ORIGENS : ORIGENS.except("central")
  end

  def carregar_parametros
    @origem = params[:origem].presence_in(origens.keys) || origens.keys.first
    @caminho = params[:caminho].presence || Current.empresa&.arquivo_mdb.presence || LeitorMdb.caminho_padrao
    @tabela = params[:tabela].to_s
  end

  def carregar_tabelas
    @tabelas = []
    @sem_chave = []

    if @origem == "central"
      lista = ImportadorCentral.tabelas
      @tabelas = lista[:disponiveis].map { |t| { nome: t[:nome], rotulo: "#{t[:nome]} (~#{t[:linhas]} linhas)" } }
      @sem_chave = lista[:sem_chave]
    else
      leitor = LeitorMdb.new(@caminho)
      @caminho_real = leitor.caminho
      @tabelas = leitor.tabelas.map { |t| { nome: t, rotulo: "#{t} → #{ImportadorMdb.nome_staging(t)}" } }
    end
  rescue LeitorMdb::Erro, ActiveRecord::ActiveRecordError => e
    @tabelas = []
    @erro = e.message
  end
end
