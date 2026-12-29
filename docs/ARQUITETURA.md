# Arquitetura e privacidade

## Decisões

Aplicativo Swift 6 com Xcode 16+, macOS 14+. SwiftUI e Observation mantêm estado de interface na MainActor. AppKit integra Finder, seleção de pastas e ciclo da janela. Medidores, histórico e desenho radial usam formas do SwiftUI, porque Canvas e Swift Charts fecham o app quando o Metal não aceita a GPU, como em um Mac Intel virtual. Foundation, Darwin e Network fornecem dados sem processos auxiliares. Sem serviços de rede próprios ou bibliotecas externas de execução.

O pacote local BrisaCore separa cálculos, classificação, análise, índice e decisões de segurança da interface. SQLite do sistema armazena metadados em banco temporário por sessão para limitar a memória e paginar resultados. Nenhum conteúdo de documentos é indexado. Não persistir históricos ou caminhos em logs. Liberar o índice no descarte da sessão.

## Fronteiras

- SystemMetricsProviding obtém contadores Mach, memória e volume. Diferença de CPU usa ticks ocupados sobre total entre duas leituras válidas. RAM estimada combina páginas anônimas descontando purgáveis, cabeadas e comprimidas, limitada ao total físico. Pressão vem do sistema. Não confundir pressão com percentagem usada.
- ProcessProviding obtém amostras libproc e identifica apps via NSWorkspace. CPU por núcleo compara tempos acumulados e intervalo monotônico, considerando PID e instante de criação.
- HeatProviding lê temperatura e ventoinhas. HeatProbe usa duas fontes do IOKit, sem privilégios: o controlador do sistema (`AppleSMC`), presente em Intel e Apple Silicon, e os eventos de temperatura do Apple Silicon. A Apple não documenta nenhuma delas. As quatro funções de eventos que não estão nos cabeçalhos públicos são procuradas durante a execução, e a falta delas só desliga essa fonte. O código não tem comando de escrita no controlador. SensorCatalog, no BrisaCore, traduz os códigos com base nos drivers do FreeBSD e do Linux, nas notas do Asahi Linux, no Chromium e em ferramentas abertas que mapeiam a família M3. Um código sem descrição é contado e fica fora da tela. Quando as duas fontes descrevem a mesma parte, vale a do controlador. A condição térmica vem de `ProcessInfo`, API pública, e é a única avaliação exibida.
- NetworkMonitoring observa NWPathMonitor passivamente. A apresentação traduz sinais para recomendações locais.
- FileScanning percorre diretórios com prioridade de utilitário. Uma análise por vez, cancelamento cooperativo e progresso agregado. FileIndex mantém pesos, hierarquia, tempos, identidades e informações de elegibilidade. Leitura paginada, com resumo por categoria e cache agrupado pela primeira pasta abaixo de Caches. Busca e ordem usam uma forma do nome sem acentos e sem diferença entre maiúsculas e minúsculas. Usar bytes alocados quando disponíveis e explicitar estimativas.
- CleanupPolicy separa visibilidade e elegibilidade. TrashService revalida a operação e usa a Lixeira. A devolução confere dispositivo e inode do item e usa renomeação exclusiva, que falha se o destino existir. A lista de apps abertos é lida de novo para cada aplicativo e no máximo a cada segundo para cache. Uma confirmação só vale para a seleção exibida. Descartar resultados obsoletos ao iniciar outra análise.

## Permissões

Uso local fora do App Sandbox para inventário amplo e leitura de processos. Isso exige barreiras internas restritivas e não contorna TCC, SIP ou permissões Unix. Nenhum helper privilegiado, sudo ou acesso de acessibilidade. Ler pastas pessoais apenas ao iniciar o escopo. NSOpenPanel para pastas adicionais. Mostrar bloqueios e orientar Ajustes do Sistema › Privacidade e Segurança › Arquivos e Pastas. Acesso Total ao Disco é opcional e pode exigir reabrir o Brisa. Não ampliar a política de limpeza quando ele estiver ativo.

Não seguir links. Conferir componentes do caminho, volume, identidade, tipo, tamanho, datas, elegibilidade e permissões na execução. Se houver dúvida, ignorar. Toda movimentação por URL tem uma janela residual de concorrência com mudanças externas. Manter a revalidação junto à chamada da Lixeira. Nunca usar remoção definitiva como alternativa. Testar em uma conta descartável antes de usar com dados pessoais.
