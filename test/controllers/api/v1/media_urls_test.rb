require "test_helper"

# Passo 4 da migração: a API devolve endereços com prazo (não o redirect permanente do Active Storage),
# com o id de cada anexo, e só a quem tem acesso ativo
class Api::V1::MediaUrlsTest < ActionDispatch::IntegrationTest
  def create_user(name)
    User.create!(first_name: name, last_name: "Teste", email: "#{name.downcase}-#{SecureRandom.hex(3)}@example.test", password: "password123")
  end

  def auth(user)
    { "Authorization" => "Bearer #{JWT.encode({ user_id: user.id, exp: 1.hour.from_now.to_i }, Rails.application.credentials.secret_key_base)}" }
  end

  setup do
    @owner = create_user("Dono")
    @buyer = create_user("Comprador")
    @horse = @owner.horses.create!(name: "Zéfiro", age: 2015, height_cm: 1.6, gender: "Stallion", color: "Gray")
    @horse.images.attach(io: StringIO.new("foto"), filename: "z.jpg", content_type: "image/jpeg")
    @horse.videos.attach(io: StringIO.new("video"), filename: "z.mov", content_type: "video/mp4")
  end

  def json = JSON.parse(response.body)

  test "o cavalo traz endereços com prazo e o id de cada anexo, e já não o redirect permanente" do
    get "/api/v1/horses/#{@horse.id}", headers: auth(@owner)
    assert_response :success

    assert_equal 1, json["images"].size
    assert_equal 1, json["videos"].size
    (json["images"] + json["videos"]).each { |url| assert_not_includes url, "/blobs/redirect/" }
    assert_equal @horse.images.first.id, json["image_items"].first["id"]
    assert_equal json["images"].first, json["image_items"].first["url"]
    assert_equal @horse.videos.first.id, json["video_items"].first["id"]
  end

  test "prazo: 10 minutos nas fotos e 30 nos vídeos" do
    assert_equal 10.minutes, MediaUrls::PHOTO_URL_TTL
    assert_equal 30.minutes, MediaUrls::VIDEO_URL_TTL
  end

  test "a lista de cavalos também traz endereços com prazo" do
    get "/api/v1/horses", headers: auth(@owner)
    horse = json.find { |h| h["id"] == @horse.id }
    assert_not_includes horse["images"].first, "/blobs/redirect/"
    assert_equal @horse.images.first.id, horse["image_items"].first["id"]
  end

  test "recebidos: com o acesso ativo vêm as fotos" do
    UserHorse.create!(horse: @horse, user: @buyer, shared_by: @owner.id, status: "active")
    get "/api/v1/received", headers: auth(@buyer)
    assert_equal 1, json.find { |h| h["id"] == @horse.id }["images"].size
  end

  %w[revoked pending_approval].each do |status|
    test "recebidos: com o acesso #{status} não vem nenhum endereço de foto" do
      UserHorse.create!(horse: @horse, user: @buyer, shared_by: @owner.id, status: status)
      get "/api/v1/received", headers: auth(@buyer)
      horse = json.find { |h| h["id"] == @horse.id }
      assert_equal [], horse["images"]
      assert_equal [], horse["image_items"]
    end
  end

  test "apagar uma foto pelo id (frontend novo)" do
    image_id = @horse.images.first.id
    put "/api/v1/horses/#{@horse.id}", params: { horse: { name: "Zéfiro" }, deleted_image_ids: [image_id] }, headers: auth(@owner)
    assert_response :success
    assert_equal 0, @horse.reload.images.count
    assert_equal 1, @horse.videos.count
  end

  test "apagar um vídeo pelo id (frontend novo)" do
    put "/api/v1/horses/#{@horse.id}", params: { horse: { name: "Zéfiro" }, deleted_video_ids: [@horse.videos.first.id] }, headers: auth(@owner)
    assert_equal 0, @horse.reload.videos.count
  end

  # No Cloudinary e no R2 o endereço com prazo contém a chave do blob (nos testes, o disco cifra-a)
  test "transição: o frontend antigo apaga com um endereço com prazo, que contém a chave do blob" do
    url = "https://api.cloudinary.com/v1_1/x/image/download?expires_at=1&public_id=#{@horse.images.first.blob.key}&signature=y"
    put "/api/v1/horses/#{@horse.id}", params: { horse: { name: "Zéfiro" }, deleted_images: [url] }, headers: auth(@owner)
    assert_equal 0, @horse.reload.images.count
  end

  test "transição: o frontend antigo apaga com o endereço permanente de antes (url_for)" do
    # O endereço que o controlador gerava com url_for(anexo) neste pedido de teste
    url = Rails.application.routes.url_helpers.rails_blob_url(@horse.images.first.blob, host: "www.example.com", protocol: "http")
    assert_includes url, "/blobs/redirect/"
    put "/api/v1/horses/#{@horse.id}", params: { horse: { name: "Zéfiro" }, deleted_images: [url] }, headers: auth(@owner)
    assert_equal 0, @horse.reload.images.count
  end

  test "o endereço de uma foto de outro cavalo não apaga nada (nem a desse cavalo, nem as deste)" do
    other = @owner.horses.create!(name: "Outro", age: 2016, height_cm: 1.6, gender: "Mare", color: "Bay")
    other.images.attach(io: StringIO.new("x"), filename: "o.jpg", content_type: "image/jpeg")
    other.videos.attach(io: StringIO.new("y"), filename: "o.mov", content_type: "video/mp4")
    other_image_url = "https://api.cloudinary.com/v1_1/x/image/download?public_id=#{other.images.first.blob.key}"
    other_video_url = "https://api.cloudinary.com/v1_1/x/video/download?public_id=#{other.videos.first.blob.key}"
    other_redirect = Rails.application.routes.url_helpers.rails_blob_url(other.images.first.blob, host: "www.example.com", protocol: "http")

    put "/api/v1/horses/#{@horse.id}",
        params: { horse: { name: "Zéfiro" }, deleted_images: [other_image_url, other_redirect], deleted_videos: [other_video_url] },
        headers: auth(@owner)

    assert_response :success
    assert_equal 1, other.reload.images.count
    assert_equal 1, other.videos.count
    assert_equal 1, @horse.reload.images.count
    assert_equal 1, @horse.videos.count
  end

  test "um id de outro cavalo não apaga nada" do
    other = @owner.horses.create!(name: "Outro", age: 2016, height_cm: 1.6, gender: "Mare", color: "Bay")
    other.images.attach(io: StringIO.new("x"), filename: "o.jpg", content_type: "image/jpeg")
    put "/api/v1/horses/#{@horse.id}", params: { horse: { name: "Zéfiro" }, deleted_image_ids: [other.images.first.id] }, headers: auth(@owner)
    assert_equal 1, other.reload.images.count
    assert_equal 1, @horse.reload.images.count
  end
end
