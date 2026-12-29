# Alertas

App de iPhone sem mapa: velocidade, radares, troços de velocidade média, polícia marcada por ti e acidentes (com chave TomTom).
Fala em português, com o ecrã desligado. Os dados atualizam-se sozinhos todas as semanas.

- `App/Nucleo.swift` lógica dos avisos (testada em `Testes/main.swift`)
- `App/Servico.swift` GPS em segundo plano e voz
- `App/App.swift` ecrã e ações dos Atalhos: Iniciar alertas, Parar alertas, Marcar polícia
- `gerar_dados.py` radares e limites a partir do OpenStreetMap
- `.github/workflows/alertas.yml` dados semanais e compilação da app

Dados: © colaboradores do OpenStreetMap, ODbL.
