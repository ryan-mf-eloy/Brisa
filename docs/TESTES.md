# Roteiro de validação

Usar Xcode 16+ em macOS 14 ou posterior. Começar em conta de teste com arquivos descartáveis. Não conceder Acesso Total ao Disco no primeiro teste. Nunca usar documentos pessoais ou aplicativos instalados para testar remoção.

## Automação

Executar `swift test --package-path BrisaCore` e `xcodebuild -project Brisa.xcodeproj -scheme Brisa -destination 'platform=macOS' test`. O primeiro cobre o núcleo. O segundo requer sessão gráfica e autorização de automação para XCUITest. Conferir também a compilação Release.

O fluxo de trabalho [Validação](../.github/workflows/validacao.yml) faz o mesmo em macOS 15, com Apple Silicon e Intel, a cada envio ao GitHub. As capturas de tela ficam nos artefatos `capturas-macos-15` e `capturas-macos-15-intel`.

| Conjunto | O que cobre | Arquivos usados |
|---|---|---|
| `InventoryTests`, `CleanupTests`, `MetricsTests`, `SensorTests` | Análise, proteção, busca, agrupamento, seleção, interrupção, devolução, motivos de falha, fórmulas e leitura de sensores | Pasta temporária própria e uma Lixeira simulada |
| `LibraryFlowTests`, `MacIntegrationTests` | Fluxo completo do app, permissões negadas, cancelamento, Lixeira real, comparação de métricas com o sistema e sensores da máquina, quando existem | Pasta temporária própria. O item enviado à Lixeira volta por devolução. Nada é apagado da Lixeira |
| `NavigationTests`, `CleanupFlowTests` | Telas, seleção, confirmação, envio, desfazer, teclado, análise cancelada, erro e capturas na janela padrão e na mínima | Pasta descartável indicada por `BRISA_TEST_HOME`, aceita só em Debug |

Se um teste da Lixeira for interrompido no meio, pode restar nela um arquivo de teste com nome aleatório ou `Editor 1.dmg`. Ele pode ser apagado.

## Roteiro manual no Mac

1. Abrir e comparar CPU, RAM, pressão e ocupação com Monitor de Atividade e Finder, em repouso e com um app em uso. Verificar a primeira amostra, a explicação das diferenças e horário. Verificar CPU de processo multicore acima de 100% quando ocorrer. Minimizar por um minuto, restaurar e conferir retomada sem intervalo falso.
2. Abrir um editor com documento descartável não salvo. Pedir encerramento pelo Brisa, cancelar no editor e verificar que o documento permanece. Confirmar que processos essenciais não oferecem essa ação.
3. Na conta de teste, negar Downloads na primeira análise. Conferir erro localizado, orientação e continuidade nos demais locais. Repetir com permissão. A análise profunda pode pedir mais acessos. Verificar que proteção e seleção não mudam ao ampliar acesso.
4. Criar em Downloads uma pasta BrisaTeste contendo arquivo vazio, arquivo de texto normal, arquivo de teste com modificação de 200 dias atrás, pasta vazia, pasta com arquivo oculto, link apontando para outra pasta descartável e dois hard links. Usar somente essa pasta na análise rápida. Conferir contagens, totais, categorias, lista e gráfico. Nenhum link deve ser seguido. Cancelar uma varredura grande, conferir resultado parcial sem alteração no disco e iniciar outra.
5. Marcar candidatos descartáveis, aplicar filtro que os oculte, revisar todos e cancelar. Confirmar que nada mudou. Em outra rodada, substituir um arquivo antes da confirmação. Conferir que é ignorado. Confirmar a limpeza de um único arquivo descartável, localizar na Lixeira, usar Desfazer envio no Brisa e conferir conteúdo. Repetir com Colocar de Volta no Finder. Fazer as duas verificações sem Acesso Total ao Disco e com ele. Interromper um envio com muitos arquivos de teste e conferir o que foi e o que ficou. Testar pasta que deixou de estar vazia. Forçar erro de permissão em um dos itens e conferir relatório individual. A Lixeira não deve ser esvaziada.
6. Usar somente um .app de teste criado para isso em ~/Applications. Conferir bloqueio quando aberto, confirmação separada quando fechado e permanência de dados associados. Restaurar pela Lixeira.
7. Em uma conta com iCloud Drive, criar em Documentos uma pasta de teste com um arquivo já sincronizado e outro disponível só na nuvem. Conferir que nenhum pode ser marcado e que nada é baixado. Criar um projeto de teste com `git init` e um arquivo vazio dentro. Conferir que ele aparece protegido.
8. Desativar e reativar a conexão pelos Ajustes do Sistema. Conferir indicadores sem tráfego de teste e sem alteração pelo app. Verificar estados sem dados em fontes restritas.
9. Testar teclado (setas, espaço e retorno na lista da Limpeza), VoiceOver, reduzir movimento, 960 × 640 e 1200 × 800. Capturar telas e comparar com a referência principal. Usar Instruments para verificar uso de CPU em repouso, suspensão e evolução da memória durante busca profunda. Registrar versão, modelo do Mac, resultados, falhas e capturas sem caminhos pessoais.

10. Em Temperatura, comparar o ponto mais quente e as ventoinhas com outro monitor, em repouso e durante uma compilação ou exportação de vídeo. Conferir se o valor sobe e desce com a carga, se os nomes fazem sentido para o modelo e se nenhum sensor fica parado em um valor improvável. Usar Copiar leituras e guardar o resultado com o modelo do Mac. Conferir °C e °F, a pausa com a janela oculta e um MacBook sem ventoinha.

Na automação, a máquina Intel informa os sensores do Mac que a hospeda, e a Apple Silicon não informa nenhum. As capturas `08` e `09` mostram o que cada uma informou. As capturas `30` a `35` usam valores inventados pelo teste, com a variável `BRISA_TEST_SENSORS`, aceita só em Debug, e a tela mostra Dados de teste.

Não publicar nem distribuir uma compilação sem validar as operações reais de sistema e o tratamento de erros.
