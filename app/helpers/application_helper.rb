module ApplicationHelper
  def formatar_data(data)
    data&.strftime("%d/%m/%Y")
  end

  def formatar_data_hora(data)
    data&.strftime("%d/%m/%Y %H:%M")
  end

  # Um link para uma rota que o usuário logado não pode abrir some da tela, de
  # modo que cada tela só oferece o que o master marcou no cadastro dele. Ver
  # Permissao. Portado do app Agetur.
  def link_to(*args, &block)
    url, html_options = block ? args.first(2) : args[1, 2]
    rota_permitida?(url, html_options) ? super : "".html_safe
  end

  def rota_permitida?(url, html_options = nil)
    return true if url.nil? || !usuario_signed_in? || current_usuario.master?

    uri = URI.parse(url_for(url))
    return true if uri.host.present? && uri.host != request.host
    return true unless uri.path.to_s.start_with?("/")

    metodo = html_options.is_a?(Hash) ? (html_options[:method] || html_options.dig(:data, :turbo_method)) : nil
    metodo = (metodo || :get).to_s.downcase
    # Listagens repetem as mesmas rotas com outros ids: reconhece cada formato uma vez.
    (@rotas_permitidas ||= {}).fetch([ uri.path.gsub(/\d+/, "0"), metodo ]) do |chave|
      rota = Rails.application.routes.recognize_path(uri.path, method: metodo)
      @rotas_permitidas[chave] = !Permissao.verificado?(rota[:controller]) || pode_acessar?(rota[:controller], rota[:action])
    end
  rescue ActionController::RoutingError, URI::InvalidURIError
    true
  end
end
