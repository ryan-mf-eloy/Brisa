# Relatório de implementação

## Entrega

O repositório inicial continha apenas a licença MIT, preservada. A especificação, o plano, a arquitetura, o design system e o roteiro de testes foram registrados antes da implementação. O projeto local inclui os destinos Brisa, BrisaTests e BrisaUITests, um esquema compartilhado, o pacote Swift BrisaCore e os recursos visuais do aplicativo.

| Etapa | O que está no código | Verificação pendente |
|---|---|---|
| Fundação | Janela nativa, marca de vento própria, tema, navegação, busca, estados e atalhos | Capturas e interação no macOS |
| Monitoramento | Diferenças de CPU, estimativa de RAM, pressão do sistema, histórico e capacidade do volume | Consistência com contadores reais, retomada, energia |
| Processos | Identidade por PID e início, tempo de CPU por núcleo, memória residente, grupos estimados, encerramento normal confirmado | Precisão, autorização e recusa pelo app real |
| Análise | Escopos rápidos e análise recursiva do disco interno, progresso, cancelamento, índice SQLite temporário | TCC, firmlinks e escala de um volume APFS completo |
| Explorador | Até quatro níveis por visão, agregação de setores pequenos, navegação por pasta e paginação de 100 itens | Renderização, acessibilidade e desempenho no Mac |
| Revisão | Motivos, datas, filtros, seleção e confirmação congelada com passo adicional para apps | Fluxo completo de interface e confirmação |
| Lixeira | Verificação por descritores, revalidação de metadados, validação de apps, movimento pelo FileManager e resultado por item | Lixeira real e restauração no macOS |
| Rede | Observação passiva de rota e recomendações condicionadas ao estado | Mudanças reais de interface, modo de economia de dados e rotas |

## Verificações executadas

Ambiente Debian Linux x86_64, Swift 6.1.2 e SQLite 3.46.1. Ferramentas instaladas fora da pasta do projeto.

| Verificação | Resultado |
|---|---|
| `swift test --package-path BrisaCore` | 12 testes aprovados, 0 falhas |
| `swift test --package-path BrisaCore -c release` | Os mesmos 12 testes aprovados, 0 falhas |
| C de acesso a arquivos | Compilado no pacote e verificado com Clang, avisos tratados como erros na variante Linux |
| Fontes Swift do app e testes nativos | Análise sintática com alvos macOS Intel e Apple Silicon. Não inclui resolução dos frameworks da Apple |
| Estrutura Xcode | Leitura do projeto com plutil e parser PBX, verificação dos três destinos e das referências do esquema |
| Recursos | Catálogo e tamanhos dos ícones conferidos sem actool |

O núcleo foi testado com diretórios temporários. Os casos incluem primeira amostra, contadores reiniciados, memória inválida, CPU multicore, recomendações de rede, pastas realmente vazias, idade, tamanho, arquivos protegidos, instaladores, caches, apps, negação de acesso via permissões Unix, cancelamento antes e durante a análise, arquivo substituído, links simbólicos e físicos, seleção deduplicada, falha parcial, paginação e agrupamento radial.

A operação de movimentação no Linux usou uma pasta de teste isolada. Nenhum dado real do usuário foi removido. Uma checagem auxiliar de tipos dos serviços usou interfaces substitutas temporárias fora do projeto. Ela não comprova compatibilidade com o SDK da Apple. Não há provedor de métricas fictícias na aplicação.

## Limites da entrega

O ambiente não contém macOS, Xcode ou SDK da Apple. Não foi possível gerar ou abrir um .app, validar a aparência exata, executar XCUITest, medir desempenho nativo nem verificar permissões TCC, leitura real de processos, pressão, rede e Lixeira. O projeto inclui testes nativos para leituras reais, envio e restauração de um arquivo descartável e navegação básica, além do [roteiro manual](TESTES.md). A [revisão visual](../design-qa.md) permanece bloqueada.

O indicador inicial de pressão via sysctl é opcional. Se não estiver disponível, o app aguarda eventos do macOS. CPU e RAM são aproximações sujeitas aos intervalos de amostragem. Classificar um serviço como de segundo plano é uma inferência. Não há promessa de ganho de desempenho.

A análise conta blocos alocados de arquivos regulares acessíveis, agrega pacotes e evita seguir vínculos. Não inclui o custo de metadados dos diretórios, snapshots e demais volumes. O armazenamento APFS pode compartilhar blocos. O Brisa exibe até 100 exemplos de ocorrências e a primeira negativa, preservando a contagem total. A estimativa do cache é marcada como desatualizada após 15 minutos.

A verificação de aplicativos utiliza localização, tipo de pacote, proprietário, identificador e sessão. A política é conservadora e pode bloquear itens de terceiros. A Lixeira usa caminhos do sistema. Existe um intervalo residual entre a verificação final e a movimentação, portanto evite reorganizar a mesma pasta durante o envio. Nunca há tentativa de apagar definitivamente.

**Próxima validação** — abrir o [projeto](../Brisa.xcodeproj) em um Mac de teste, executar os comandos do [README](../README.md) e concluir o roteiro com arquivos descartáveis antes do uso em dados pessoais.
