require "test_helper"

# No Cloudinary, o original vem do recurso guardado (pasta e tipo certos), não de blob.download
class MediaOriginalTest < ActiveSupport::TestCase
  # Substitui temporariamente um método de classe (sem minitest/mock, que não carrega neste projeto)
  def with_stub(klass, method_name, replacement)
    original = klass.method(method_name)
    klass.define_singleton_method(method_name, &replacement)
    yield
  ensure
    klass.define_singleton_method(method_name, original)
  end

  test "procura primeiro na pasta e com o tipo do content_type, e descarrega o secure_url" do
    pedidos = []
    resource = lambda do |public_id, resource_type:|
      pedidos << [public_id, resource_type]
      raise Cloudinary::Api::NotFound, "não" unless public_id == "HorsesInPocket/abc" && resource_type == "video"
      { "secure_url" => "https://res.cloudinary.com/x/video/upload/v1/HorsesInPocket/abc.mp4" }
    end

    with_stub(Cloudinary::Api, :resource, resource) do
      with_stub(MediaOriginal, :download, ->(url) { "bytes de #{url}" }) do
        bytes = MediaOriginal.cloudinary("abc", folder: "HorsesInPocket", content_type: "video/mp4")
        assert_equal "bytes de https://res.cloudinary.com/x/video/upload/v1/HorsesInPocket/abc.mp4", bytes
      end
    end
    assert_equal ["HorsesInPocket/abc", "video"], pedidos.first
  end

  test "se não existir em lado nenhum, NotFound" do
    with_stub(Cloudinary::Api, :resource, ->(*, **) { raise Cloudinary::Api::NotFound, "não" }) do
      assert_raises(MediaOriginal::NotFound) do
        MediaOriginal.cloudinary("abc", folder: "HorsesInPocket", content_type: "image/jpeg")
      end
    end
  end

  test "sem Cloudinary (por exemplo o disco nos testes) usa blob.download" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("disco"), filename: "a.jpg", content_type: "image/jpeg")
    assert_equal "disco", MediaOriginal.fetch(blob)
  end
end
