# ATENÇÃO: o Render NÃO usa este Dockerfile. O serviço do backend corre como app Ruby nativa,
# com o Build Command "bundle install && bundle exec rails db:migrate" (definido no painel do Render).
# Este ficheiro só serve para correr a app num contentor localmente.

# Usa uma imagem base Ruby
FROM ruby:3.2

# Define o diretório de trabalho
WORKDIR /app

# Instala dependências do sistema
RUN apt-get update -qq && apt-get install -y build-essential libpq-dev nodejs postgresql-client

# Copia o Gemfile e o Gemfile.lock
COPY Gemfile Gemfile.lock ./

# Instala gems
RUN bundle install

# Copia o restante da aplicação
COPY . .

# Configura o ambiente de produção (podes ajustar conforme necessário)
ENV RAILS_ENV=production


# Configura a porta
EXPOSE 3000

# Corre as migrações pendentes e depois inicia o servidor.
# (O bin/docker-entrypoint não era usado, por isso as migrações nunca corriam no deploy.)
CMD ["sh", "-c", "bundle exec rails db:migrate && exec bundle exec puma -C config/puma.rb"]
