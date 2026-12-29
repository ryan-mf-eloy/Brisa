# Brisa · especificação de produto

Utilitário local para quem usa Mac e quer entender consumo e recuperar espaço com controle sobre cada remoção. Primeira versão em português brasileiro para macOS 14 ou posterior, Intel e Apple Silicon. O usuário abre pelo Xcode. Sem conta, anúncios, servidor, telemetria, rotina ao iniciar a sessão ou serviço privilegiado.

## Fluxo e contratos

1. Abrir o painel sem pedir acesso a arquivos pessoais. Cada leitura tem sua própria validade. A primeira diferença de contadores depende de duas amostras.
2. Investigar uma métrica, inspecionar processos ou consultar o caminho de rede.
3. Em Armazenamento, definir locais, iniciar análise e acompanhar escopo, pasta, contagem, bytes, tempo e eventuais restrições. Cancelar mantém a parte observada apenas para consulta.
4. Explorar a árvore, navegar pelos níveis, conferir o que ficou de fora e abrir a revisão. Descoberta e autorização de remoção são decisões distintas.
5. Filtrar, inspecionar, marcar e conferir cada item, inclusive os ocultos pelo filtro. Nada começa marcado. Marcar em massa só em Cache, Vazios e Instaladores, por ação explícita. No resumo, permitir retirar itens, nunca acrescentar. Confirmar apps separadamente.
6. Revalidar cada item, mover para a Lixeira com progresso e opção de interromper e mostrar relatório individual. Atualizar a capacidade e invalidar o inventário usado. Oferecer a devolução ao local original, sem substituir arquivos e somente se o item na Lixeira for o mesmo que foi enviado.

## Requisitos verificáveis

| Área | Dados e ações | Estados e riscos | Aceitação |
|---|---|---|---|
| Painel | CPU global por diferença de ticks, RAM estimada, pressão independente, capacidade usada/livre, cache em disco da análise. Atualização manual e detalhes | Aguardando, disponível, parcial, indisponível, desatualizado e falha. O macOS pode contabilizar memória de outra forma | Amostras reais com horário, sem zeros artificiais ou séries inventadas. CPU e RAM a cada 3 s, janela de 5 min, volume a cada 30 s. Suspender coletas com janela oculta |
| Processos | Nome, classificação, PID, CPU por núcleo e memória residente acessível. Ordenar, filtrar, abrir app ou Monitor de Atividade, pedir encerramento normal | Acesso parcial, processo encerrado, PID reutilizado, consumo sustentado, documentos não salvos e recusa | Atualizar a cada 5 s na seção. Identificar maiores consumidores. Revalidar identidade e limitar a ação a apps gráficos do usuário, sem encerrar à força |
| Temperatura | Sensores do Mac por parte, ponto mais quente, média, mínima e máxima da sessão, histórico de 10 min, ventoinhas, condição térmica e limite de velocidade do processador. °C ou °F, busca e cópia das leituras | Sem sensor, sem ventoinha, sensor desligado, código desconhecido, valor impossível e aquecimento. Os sensores não são documentados pela Apple | Atualizar a cada 3 s com a janela visível. Nunca alterar ventoinhas. Avaliar só pela condição informada pelo macOS. Mostrar o código original ao lado do nome. Não preencher intervalos sem leitura |
| Rede | Rota padrão, interface, restrição de dados, custo, IPv4, IPv6 e DNS | Aguardando, indisponível, requer conexão ou rota disponível. Rota não comprova acesso à internet | Reagir a mudanças e recomendar somente a partir do observado. Nenhuma sonda externa ou ajuste automático |
| Análise rápida | Caches pessoais, Downloads, Aplicativos e pastas locais escolhidas. Ler somente os escopos marcados | Cancelada, vazia, concluída, parcial por acesso ou falha. Não baixar conteúdo remoto | Progresso honesto sem total fictício, cancelar sem habilitar limpeza, indicar erros de leitura e permitir nova tentativa |
| Análise profunda | Inventário recursivo dos dados locais acessíveis do disco de inicialização, sem cruzar para outros volumes. Metadados e pesos por pasta | Lacunas por TCC, arquivos de nuvem, snapshots, clones e áreas de sistema. Não deduzir lixo da diferença | Não duplicar vínculos físicos ou escopos sobrepostos. Mostrar cobertura, totais, segmentos e lista navegável até arquivos individuais |
| Revisão | Categorias, texto, tamanho, data, localização, risco, ordem, seleção e Finder | Vazio, sem resultados, item protegido, revisável, selecionado. Datas ausentes ou incorretas não comprovam desuso | Expor tipo, caminho, motivo, data, impacto e tamanho estimado. Mesma identidade conta uma vez. Critérios editáveis de 180 dias e 500 MB por padrão |
| Limpeza | Resumo congelado e confirmado, operação individual e relatório | Alterado, inacessível, em execução, protegido, enviado ou falha. A Lixeira não libera necessariamente espaço | Sem exclusão permanente, elevação, remoção implícita de associados ou seleção automática. Falhas independentes não interrompem o lote |

## Regras para candidatos

- Cache em disco é conteúdo regenerável apenas quando o aplicativo responsável assim o trata. Avisar sobre reconstrução, downloads e perda de dados temporários. Manter fora da seleção caches sensíveis e de apps em execução identificados.
- Arquivo vazio tem comprimento lógico zero. Pasta vazia não contém nem entradas ocultas. Não confundir falha de enumeração com ausência de filhos.
- Antiguidade usa modificação, não último uso. Arquivos grandes, antigos e instaladores podem continuar essenciais. Mostrar por que foram sugeridos. Limitar ação a locais pessoais elegíveis.
- Tratar .app como unidade. Só considerar terceiros fechados, em diretórios de instalação suportados e com permissão. Não inferir resíduos, não limpar preferências nem suporte de aplicativo.
- Inventário pode exibir itens protegidos. Nenhuma ação para sistema, outras contas, itens ocultos sensíveis, cópias de segurança, estruturas de bibliotecas, vínculos, pacotes internos, credenciais, downloads em andamento, arquivos de projetos com controle de versão (Git, Mercurial ou Subversion) e dados de provedores de nuvem. Não oferecer exclusão permanente em caso de erro.

## Limites

Não prometer liberar RAM, acelerar a rede, prolongar a vida útil do Mac ou recuperar exatamente o total selecionado. Aplicativos podem recusar encerramento. O inventário não é uma fotografia atômica do disco. Não há desinstalador privilegiado, deduplicação de conteúdo nem limpeza agendada.
