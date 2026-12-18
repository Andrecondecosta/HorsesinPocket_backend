require "digest"

# Copia os ficheiros ORIGINAIS dos blobs para outro serviço do Active Storage (o R2),
# com a mesma chave, confirmando tamanho e checksum. Não altera nenhum blob na base de dados
# (o service_name continua o mesmo). Pode correr-se várias vezes: o que já está certo no destino
# é saltado. Usado por rake media:copy_to_r2 (passo 3 de docs/plano-migracao-r2.md, no frontend).
class MediaCopy
  Result = Struct.new(:blob_id, :estado, keyword_init: true)

  def initialize(target:, dry_run: false, log: $stdout)
    @target = target
    @dry_run = dry_run
    @log = log
  end

  def call(blobs = ActiveStorage::Blob.order(:id))
    total = blobs.count
    blobs.find_each.with_index(1).map do |blob, i|
      estado = copy(blob)
      @log.puts "[#{i}/#{total}] blob #{blob.id}: #{estado}"
      Result.new(blob_id: blob.id, estado: estado)
    end
  end

  private

  def copy(blob)
    existe = @target.exist?(blob.key)
    return "ja_existe_ok" if existe && same_checksum?(blob)

    # A simulação também vai buscar e confirma o original, para dar o mesmo resultado que a cópia
    # a sério (nao_existe, origem_diferente); só não envia nada para o destino
    bytes = MediaOriginal.fetch(blob)
    problema = origin_problem(blob, bytes)
    return problema if problema

    if @dry_run
      existe ? "seria_substituido (no destino com checksum diferente)" : "seria_copiado"
    else
      upload(blob, bytes, motivo: existe ? "substituido" : "copiado")
    end
  rescue MediaOriginal::NotFound => e
    "nao_existe: #{e.message}"
  rescue StandardError => e
    "erro: #{e.class}: #{e.message.to_s[0, 200]}"
  end

  def origin_problem(blob, bytes)
    return "origem_diferente (tamanho #{bytes.bytesize} em vez de #{blob.byte_size})" if bytes.bytesize != blob.byte_size
    return "origem_diferente (checksum)" if blob.checksum.present? && Digest::MD5.base64digest(bytes) != blob.checksum

    nil
  end

  def upload(blob, bytes, motivo:)
    # O checksum vai como Content-MD5: o destino recusa o ficheiro se os bytes não baterem certo
    @target.upload(blob.key, StringIO.new(bytes), checksum: blob.checksum,
                                                  content_type: blob.content_type, filename: blob.filename)
    same_checksum?(blob) ? motivo : "erro: depois da cópia, o checksum no destino é diferente"
  end

  # No S3/R2 o ETag de um upload simples é o MD5 em hexadecimal; noutros serviços lê-se o ficheiro
  def same_checksum?(blob)
    return false if blob.checksum.blank?

    if @target.respond_to?(:bucket)
      etag = @target.bucket.object(blob.key).etag.to_s.delete('"')
      etag == blob.checksum.unpack1("m0").unpack1("H*")
    else
      Digest::MD5.base64digest(@target.download(blob.key)) == blob.checksum
    end
  end
end
