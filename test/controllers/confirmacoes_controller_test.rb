require "test_helper"

class ConfirmacoesControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in usuarios(:master) }

  test "lista as remessas da data e baixa a confirmação" do
    Empresa.create!(emp_id: "1", snome: "Central", scodmunicipio: "2304400")
    %w[0 9].each.with_index(1) do |tipo, isql|
      Remessa.create!(codapr: "1", snomearquivotexto: "B0010408.261", isql: isql, sregistro: tipo.ljust(600), datarem: Date.new(2026, 8, 4))
    end

    get new_confirmacao_path(data: "2026-08-04")
    assert_select "td", text: "B0010408.261"

    post confirmacoes_path, params: { nome_arquivo: "B0010408.261" }
    assert_response :success
    assert_match "C0010408.261", response.headers["Content-Disposition"]
  end

  test "remessa inexistente volta para a lista com o erro" do
    post confirmacoes_path, params: { nome_arquivo: "B9999999.999", data: "2026-08-04" }

    assert_redirected_to new_confirmacao_path(data: "2026-08-04")
    assert_match "não encontrada", flash[:alert]
  end
end
