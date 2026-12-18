require "net/http"

# Vai buscar os bytes ORIGINAIS de um blob do Active Storage.
#
# No Cloudinary não se usa blob.download: o método da gem activestorage-cloudinary-service
# (0.2.3) descarrega por um endereço que pode devolver uma versão convertida em vez do
# original (aconteceu com vídeos MP4, devolvidos como MOV), e devolve uma resposta vazia
# quando o ficheiro não existe. Aqui pede-se ao Cloudinary o recurso guardado (pasta e tipo
# certos) e descarrega-se o seu secure_url, que é o ficheiro original.
#
# Usado pela cópia de segurança (rake media:backup) e pela cópia para o R2.
class MediaOriginal
  class NotFound < StandardError; end

  CLOUDINARY_SERVICE = "ActiveStorage::Service::CloudinaryService".freeze
  RESOURCE_TYPES = %w[image video raw].freeze

  def self.fetch(blob)
    if blob.service.class.name == CLOUDINARY_SERVICE
      cloudinary(blob.key, folder: storage_option(blob.service_name, "folder"), content_type: blob.content_type)
    else
      blob.download
    end
  rescue ActiveStorage::FileNotFoundError
    raise NotFound, "não existe no serviço #{blob.service_name}"
  end

  def self.cloudinary(key, folder:, content_type:)
    resource = find_cloudinary_resource(key, folder: folder, content_type: content_type)
    raise NotFound, "não existe no Cloudinary" unless resource

    download(resource["secure_url"])
  end

  # Procura primeiro na pasta configurada e com o tipo provável (pelo content_type)
  def self.find_cloudinary_resource(key, folder:, content_type:)
    public_ids = [(folder.present? ? "#{folder}/#{key}" : nil), key].compact.uniq
    public_ids.product(resource_types_for(content_type)).each do |public_id, type|
      return Cloudinary::Api.resource(public_id, resource_type: type)
    rescue Cloudinary::Api::NotFound
      next
    end
    nil
  end

  def self.resource_types_for(content_type)
    first = case content_type.to_s
            when %r{\Avideo/} then "video"
            when %r{\Aimage/} then "image"
            else "raw"
            end
    [first] + (RESOURCE_TYPES - [first])
  end

  def self.download(url, redirects_left: 3)
    response = Net::HTTP.get_response(URI(url))
    if response.is_a?(Net::HTTPRedirection) && redirects_left.positive?
      return download(response["location"], redirects_left: redirects_left - 1)
    end
    raise NotFound, "o Cloudinary respondeu #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    response.body
  end

  def self.storage_option(service_name, option)
    @storage_config ||= ActiveSupport::ConfigurationFile.parse(Rails.root.join("config", "storage.yml"))
    @storage_config.dig(service_name.to_s, option)
  end
end
