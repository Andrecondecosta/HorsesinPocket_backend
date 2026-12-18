# Tarefas de manutenção dos ficheiros (fotos, vídeos, raios-X) do Active Storage.
# Plano completo: docs/plano-migracao-r2.md no repositório do frontend.
namespace :media do
  desc "Cópia de segurança dos ficheiros ORIGINAIS de todos os blobs para BACKUP_DIR, com manifesto e verificação de tamanho e checksum. Só lê."
  task backup: :environment do
    require "csv"
    require "digest"
    require "fileutils"

    dir = ENV["BACKUP_DIR"].presence ||
          Rails.root.join("tmp", "media-backup-#{Time.now.utc.strftime('%Y%m%d-%H%M%S')}").to_s
    files_dir = File.join(dir, "ficheiros")
    FileUtils.mkdir_p(files_dir)

    total = ActiveStorage::Blob.count
    problemas = []
    puts "Cópia de #{total} ficheiros para #{dir}"

    CSV.open(File.join(dir, "manifest.csv"), "w") do |csv|
      csv << %w[blob_id key service_name filename content_type byte_size checksum ficheiro_local estado anexos]

      ActiveStorage::Blob.order(:id).find_each.with_index(1) do |blob, i|
        # O nome local usa a chave do blob (aleatória), nunca o nome original do ficheiro
        local_name = "#{blob.id}-#{blob.key}#{File.extname(blob.filename.to_s)}"
        local_path = File.join(files_dir, local_name)

        estado =
          begin
            bytes = MediaOriginal.fetch(blob)
            File.binwrite(local_path, bytes)
            if bytes.bytesize != blob.byte_size
              "tamanho_diferente (#{bytes.bytesize} em vez de #{blob.byte_size})"
            elsif blob.checksum.blank?
              "sem_checksum"
            elsif Digest::MD5.base64digest(bytes) == blob.checksum
              "ok"
            else
              "checksum_diferente"
            end
          rescue MediaOriginal::NotFound => e
            local_name = ""
            "nao_existe: #{e.message}"
          rescue StandardError => e
            local_name = ""
            "erro: #{e.class}: #{e.message.to_s[0, 200]}"
          end

        anexos = estado == "ok" ? "" : MediaBackupReport.attachments_of(blob)
        problemas << "blob #{blob.id} (#{blob.filename}): #{estado}\n      #{anexos.presence || 'sem anexos'}" unless estado == "ok"
        csv << [blob.id, blob.key, blob.service_name, blob.filename.to_s, blob.content_type,
                blob.byte_size, blob.checksum, local_name, estado, anexos]
        puts "[#{i}/#{total}] blob #{blob.id}: #{estado}"
      end
    end

    puts
    puts "Manifesto: #{File.join(dir, 'manifest.csv')}"
    if problemas.empty?
      puts "OK: #{total} ficheiros copiados e confirmados."
    else
      puts "ATENÇÃO: #{problemas.size} de #{total} com problemas (com o cavalo e o dono a que pertencem):"
      problemas.each { |p| puts "  - #{p}" }
      exit 1
    end
  end
end

namespace :media do
  desc "Teste de ligação ao R2 (escreve, lê, confirma que o bucket é privado e que o endereço pré-assinado abre, apaga). Não toca nos blobs."
  task r2_check: :environment do
    require "digest"
    require "net/http"

    service_name = ENV["R2_CHECK_SERVICE"].presence || "r2"
    service = ActiveStorage::Blob.services.fetch(service_name.to_sym)
    key = "r2-check/#{SecureRandom.uuid}"
    data = "HorseHub r2_check #{Time.now.utc.iso8601}"
    passos = []

    begin
      service.upload(key, StringIO.new(data), checksum: Digest::MD5.base64digest(data))
      passos << "escrita com Content-MD5"

      raise "o conteúdo lido é diferente do escrito" unless service.download(key) == data
      passos << "leitura igual"

      if service.respond_to?(:bucket) # só no S3/R2
        anonymous = Net::HTTP.get_response(URI(service.bucket.object(key).public_url))
        raise "o bucket responde #{anonymous.code} a um pedido SEM assinatura: não é privado" if anonymous.is_a?(Net::HTTPSuccess)
        passos << "bucket privado (sem assinatura: #{anonymous.code})"

        url = service.url(key, expires_in: 1.minute, filename: ActiveStorage::Filename.new("check.txt"),
                               content_type: "text/plain", disposition: :inline)
        signed = Net::HTTP.get_response(URI(url))
        raise "o endereço pré-assinado respondeu #{signed.code}" unless signed.is_a?(Net::HTTPSuccess) && signed.body == data
        raise "o endereço pré-assinado não tem prazo" unless url.include?("X-Amz-Expires=60")
        passos << "endereço pré-assinado abre e expira em 60 s"
      end
    ensure
      service.delete(key)
    end

    raise "o ficheiro de teste não foi apagado" if service.exist?(key)
    passos << "apagado"

    puts "OK: ligação ao serviço #{service_name} (#{passos.join(', ')})."
  end
end

namespace :media do
  desc "Copia os originais de todos os blobs para o R2 (mesma chave, checksum confirmado). DRY_RUN=1 só lista. Não altera blobs."
  task copy_to_r2: :environment do
    target_name = ENV["COPY_TARGET_SERVICE"].presence || "r2"
    target = ActiveStorage::Blob.services.fetch(target_name.to_sym)
    dry_run = ENV["DRY_RUN"] == "1"

    puts "#{dry_run ? 'SIMULAÇÃO (nada é copiado)' : 'Cópia'} de #{ActiveStorage::Blob.count} blobs para o serviço #{target_name}"
    results = MediaCopy.new(target: target, dry_run: dry_run).call

    por_estado = results.group_by { |r| r.estado.split(/[ :]/).first }
    puts
    por_estado.sort.each { |estado, rs| puts "  #{estado}: #{rs.size} (#{rs.map(&:blob_id).join(', ')})" }

    if target.respond_to?(:bucket)
      objetos = target.bucket.objects.reject { |o| o.key.start_with?("r2-check/") }.size
      puts "Objetos no bucket #{target.bucket.name}: #{objetos}"
    end

    falhas = results.select { |r| r.estado.start_with?("erro", "origem_diferente") }
    if falhas.any?
      puts "ATENÇÃO: #{falhas.size} com erro. Nada foi alterado na base de dados; pode voltar a correr-se."
      exit 1
    end
    puts dry_run ? "Simulação terminada." : "OK: cópia terminada (os nao_existe são os blobs sem ficheiro no Cloudinary)."
  end
end

# A que cavalo e dono pertence um blob (para decidir caso a caso o que fazer com os que falham)
module MediaBackupReport
  def self.attachments_of(blob)
    ActiveStorage::Attachment.where(blob_id: blob.id).map do |attachment|
      record = attachment.record
      horse = record.is_a?(Horse) ? record : (record.respond_to?(:horse) ? record.horse : nil)
      owner = horse&.creator
      dono = owner ? "#{owner.first_name} #{owner.last_name} <#{owner.email}>".strip : "dono desconhecido"
      "#{attachment.record_type} #{attachment.record_id} (#{attachment.name}) · cavalo #{horse&.id} \"#{horse&.name}\" · #{dono}"
    end.join(" | ")
  end
end
