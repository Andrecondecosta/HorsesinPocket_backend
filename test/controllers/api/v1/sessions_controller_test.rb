# test/controllers/api/v1/sessions_controller_test.rb
require "test_helper"

class Api::V1::SessionsControllerTest < ActionDispatch::IntegrationTest
  # Os fixtures não são carregados (test_helper usa database_cleaner); cria-se o utilizador aqui
  setup do
    @user = User.create!(first_name: "Sessao", last_name: "Teste",
                         email: "sessao-#{SecureRandom.hex(3)}@example.test", password: "password123")
  end

  test "should login with valid credentials" do
    post api_v1_login_url, params: { email: @user.email, password: "password123" }
    assert_response :success
    assert_not_nil json_response["token"]
  end

  test "should not login with invalid credentials" do
    post api_v1_login_url, params: { email: "invalid@example.com", password: "wrongpassword" }
    assert_response :unauthorized
  end

  test "should not login with the wrong password" do
    post api_v1_login_url, params: { email: @user.email, password: "wrongpassword" }
    assert_response :unauthorized
  end
end
