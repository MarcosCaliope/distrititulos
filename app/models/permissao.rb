# As rotas que se pode liberar a um usuário, lidas de config/routes.rb, para
# que uma tela nova apareça no cadastro de usuários sozinha. Uma permissão é
# "controller#action"; new/edit usam a chave de create/update (o formulário e o
# envio são uma permissão só). Portado do app Agetur.
#
# Só entram os controllers que passam pela checagem: subclasses de
# ApplicationController, menos os LIVRES (página inicial, Devise, troca de
# empresa, minha senha) e os SO_MASTER (cadastros de usuários e de empresas).
module Permissao
  Item = Struct.new(:chave, :rotulo, :rotas)
  Grupo = Struct.new(:controller, :rotulo, :itens)

  MESMA_ACAO = { "new" => "create", "edit" => "update" }.freeze
  ORDEM = %w[index show create update destroy].freeze
  LIVRES = %w[HomeController DeviseController TrocaEmpresaController SenhasController].freeze
  # Telas só do master: ficam fora do formulário e são recusadas mesmo com acesso_total.
  SO_MASTER = %w[usuarios gestao/empresas].freeze

  module_function

  def livres
    LIVRES.map(&:constantize)
  end

  def chave(controller, action)
    "#{controller}##{MESMA_ACAO.fetch(action.to_s, action.to_s)}"
  end

  def controlado?(controller)
    (@controlados ||= {}).fetch(controller) do
      classe = "#{controller}_controller".camelize.safe_constantize
      @controlados[controller] = classe.present? && classe < ApplicationController && livres.none? { |livre| classe <= livre } &&
                                 SO_MASTER.exclude?(controller)
    end
  end

  # Se abrir o controller é conferido (listado ou só do master).
  def verificado?(controller)
    controlado?(controller) || SO_MASTER.include?(controller)
  end

  def grupos
    rotas = Rails.application.routes.routes.filter_map do |rota|
      controller, action = rota.defaults.values_at(:controller, :action)
      next unless controller && action && controlado?(controller)

      [ controller, chave(controller, action), "#{rota.verb} #{rota.path.spec.to_s.delete_suffix('(.:format)')}" ]
    end

    rotas.group_by(&:first).map do |controller, linhas|
      itens = linhas.group_by { |linha| linha[1] }.map do |chave, das_rotas|
        Item.new(chave, rotulo_da_acao(chave), das_rotas.map(&:last).uniq)
      end.sort_by.with_index { |item, posicao| [ ORDEM.index(item.chave.split("#").last) || ORDEM.size, posicao ] }
      Grupo.new(controller, rotulo_do_controller(controller), itens)
    end.sort_by { |grupo| I18n.transliterate(grupo.rotulo) }
  end

  def chaves
    grupos.flat_map(&:itens).map(&:chave)
  end

  def rotulo_do_controller(controller)
    I18n.t("permissoes.controllers.#{controller}", default: controller.humanize)
  end

  def rotulo_da_acao(chave)
    controller, action = chave.split("#")
    I18n.t("permissoes.acoes.#{controller}.#{action}", default: I18n.t("permissoes.acoes.#{action}", default: action.humanize))
  end
end
