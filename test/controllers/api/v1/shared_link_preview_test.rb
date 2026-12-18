require "test_helper"

# Sem sessão, o link de partilha só revela o nome do cavalo, e só enquanto não foi usado
class Api::V1::SharedLinkPreviewTest < ActionDispatch::IntegrationTest
  setup do
    @owner = User.create!(first_name: "Andre", last_name: "Teste", email: "andre-#{SecureRandom.hex(3)}@example.test", password: "password123")
    @horse = @owner.horses.create!(name: "Zéfiro", age: 2015, height_cm: 1.6, gender: "Stallion", color: "Gray")
  end

  def link_with(status)
    @horse.shared_links.create!(token: SecureRandom.urlsafe_base64(10), status: status, shared_by: @owner.id)
  end

  test "link por usar: 401 com o nome do cavalo e sem imagem" do
    get "/api/v1/horses/shared/#{link_with('active').token}"

    assert_response :unauthorized
    body = JSON.parse(response.body)
    assert_equal "Zéfiro", body["horse_name"]
    assert_not body.key?("horse_image")
  end

  test "link já usado: 401 sem o nome do cavalo" do
    get "/api/v1/horses/shared/#{link_with('used').token}"

    assert_response :unauthorized
    assert_not JSON.parse(response.body).key?("horse_name")
  end

  test "link inexistente: 404" do
    get "/api/v1/horses/shared/nao-existe"
    assert_response :not_found
  end
end
