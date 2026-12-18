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
