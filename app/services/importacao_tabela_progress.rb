# Progresso de uma importação de tabela (ImportacaoTabelaJob), no mesmo esquema
# de RemessaImportProgress: o estado fica em Rails.cache (sobrevive a recarregar a
# página) e cada mudança é transmitida por Turbo Streams para a página show.
class ImportacaoTabelaProgress
  EXPIRES_IN = 1.day

  attr_reader :id

  def self.build_id
    SecureRandom.uuid
  end

  def initialize(id)
    @id = id
  end

  def start(descricao)
    write(default_state.merge(descricao: descricao))
    broadcast_progress
  end

  def log(mensagem)
    state = read
    state[:log] << mensagem
    write(state)
    broadcast_append_log(mensagem)
  end

  def avanco(processados, total)
    state = read.merge(processed: processados, total: total)
    write(state)
    broadcast_progress(state)
  end

  def finish(sucesso:, resumo:)
    state = read.merge(status: sucesso ? "success" : "failed", resumo: resumo)
    write(state)
    broadcast_progress(state)
  end

  def state
    read
  end

  def stream_name
    "importacao_tabela_#{id}"
  end

  private

  def cache_key
    "importacao_tabela_progress/#{id}"
  end

  def default_state
    { status: "running", descricao: nil, processed: 0, total: 0, resumo: nil, log: [] }
  end

  def read
    Rails.cache.read(cache_key) || default_state
  end

  def write(state)
    Rails.cache.write(cache_key, state, expires_in: EXPIRES_IN)
  end

  def broadcast_progress(state = read)
    Turbo::StreamsChannel.broadcast_replace_to(
      stream_name,
      target: "importacao_tabela_progress",
      partial: "importacao_tabelas/progress",
      locals: { state: state }
    )
  end

  def broadcast_append_log(mensagem)
    Turbo::StreamsChannel.broadcast_append_to(
      stream_name,
      target: "importacao_tabela_log",
      partial: "importacao_tabelas/log_line",
      locals: { mensagem: mensagem }
    )
  end
end
