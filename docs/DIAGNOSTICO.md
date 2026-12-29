# Diagnóstico do Brisa

Estado encontrado na revisão de `main` em `3981b11`, antes das correções. As correções e os resultados estão no [relatório](RELATORIO.md).

**Como ler** — *Reproduzido* significa que um teste ou uma compilação mostrou o problema. *No código* significa que a leitura do código mostra o comportamento, sem execução da versão original, que não compilava. *Hipótese* ainda não foi confirmada.

## Conclusão

A base é boa: o núcleo separa análise, política e remoção, confere a identidade de cada arquivo por descritor antes de mover e nunca apaga em definitivo. O app, porém, **não compilava no Xcode 16.4**, e a limpeza era difícil de usar com dados reais: milhares de arquivos de cache soltos, 100 por página, sem desfazer.

## Prioridade 0 · impede o uso

| Problema | Evidência | Risco |
|---|---|---|
| O app não compila no Xcode 16.4. `Category` é ambíguo entre BrisaCore e o SDK | Reproduzido em macOS 15 · `CleanupView.swift:242: 'Category' is ambiguous for type lookup` | Nenhuma tela podia ser aberta |
| O app fecha segundos depois de abrir em um Mac Intel virtual. O gráfico e o medidor usam Canvas e Swift Charts, e o Metal recusa a GPU da máquina virtual | Reproduzido durante a revisão, com cinco relatórios de falha iguais · `Target device architecture is nil`. A versão original usa os mesmos recursos | Nenhum uso em Mac Intel virtual. Em Mac Intel físico, não foi testado |
| Os testes do núcleo falham no macOS. O diretório temporário passa por `/var`, que é um link, e o Brisa recusa links | Reproduzido em macOS 15 · 0 itens encontrados e interrupção por índice inválido | Nenhuma verificação da limpeza valia no sistema real |

## Prioridade 1 · limpeza e proteção de dados

| Problema | Evidência | Risco |
|---|---|---|
| Downloads em andamento (`.crdownload`, `.part`) e arquivos de chave (`.ovpn`, `.gpg`) podiam ser marcados | Reproduzido | Perda de credenciais ou de um download |
| Arquivos de projetos com Git apareciam como candidatos em Vazios e Antigos | Reproduzido · `__init__.py` dentro de um projeto aparecia como selecionável | Quebrar um projeto ao remover `__init__.py` ou similar |
| Itens sincronizados com o iCloud não eram verificados, embora a especificação os proíba | No código | Remover também dos outros aparelhos |
| Pastas de cache com nome terminado em `.app`, como `com.exemplo.editor.app`, eram tratadas como aplicativos | Reproduzido | Cache fora da contagem e aplicativo falso na lista |
| Sem devolução: depois do envio, restava procurar o item na Lixeira | No código | Erro de seleção difícil de reverter |
| Sem progresso nem interrupção durante o envio | No código | Lote grande parecia travado |
| A última confirmação não permitia retirar itens | No código | Voltar, procurar e desmarcar a cada dúvida |
| “Limpar filtros” redefinia os limites e desmarcava itens sem avisar | No código | Seleção diferente da que a pessoa montou |
| “Revisar limpeza” não reagia quando a seleção era recusada | No código | Botão aparentemente quebrado |
| Falhas do sistema apareciam com um texto único | No código | Sem saber se faltava permissão, espaço ou o próprio arquivo |

## Prioridade 2 · encontrar e revisar

| Problema | Evidência |
|---|---|
| Busca por “relatorio” não encontrava “RELATÓRIO”. Nomes gravados em forma decomposta também falhavam | Reproduzido |
| “Buscar neste nível” comparava o caminho inteiro e devolvia todos os itens da pasta | Reproduzido |
| A ordem por nome usava o caminho completo | Reproduzido |
| Motivos de itens ignorados em inglês, como “No such file or directory” | Reproduzido |
| Categorias sem quantidade nem tamanho. Cache listado arquivo por arquivo, com nomes sem significado | No código |
| Cada arquivo de cache consultava os apps abertos na thread da interface | No código |

## Prioridade 3 · monitoramento e interface

| Problema | Evidência |
|---|---|
| Atualizar logo depois de uma leitura podia zerar a CPU e apagar o gráfico | No código |
| O macOS pode repetir os contadores de CPU por um instante. A CPU ficava sem valor, e o gráfico era apagado | No código. Uma leitura sem valor ocorreu em um teste no macOS 15 |
| Espaço livre diferente do Finder, que soma o espaço liberável pelo macOS | No código |
| Coluna de CPU dos processos vazia nos primeiros 5 segundos | No código |
| Números e datas no idioma do Mac, misturados ao português da interface | No código |
| Enter com a busca vazia levava a Processos | No código |
| Na janela mínima, o terceiro cartão de métricas ficava sozinho em outra linha | No código |
| As abas da visão geral omitiam Limpeza, e nenhuma tela indicava o próximo passo | No código |
| Estados vazios com aparências diferentes e, em alguns casos, sem ação | No código |
| `~/Applications` era sugerida mesmo sem existir e virava “local ignorado” | No código |
| O ícone do cartão de cache e do estado vazio da Limpeza não aparecia: o símbolo usado não existe no macOS | Reproduzido em captura no macOS 15 |
| Em Processos, o rótulo “Ordenar” quebrava em duas linhas | Reproduzido em captura no macOS 15 |
| Na janela mínima, com 15 GB de RAM, o texto do medidor encostava nas marcas | Reproduzido em captura no macOS 15 |

## Hipóteses em aberto

- **Lixeira sem Acesso Total ao Disco** — o macOS pode impedir a leitura de `~/.Trash`. A devolução tenta mover o item sem listar a pasta e, se for negada, orienta a usar Colocar de Volta.
- **`faccessat` com `AT_SYMLINK_NOFOLLOW`** — versões antigas do macOS podem recusar a opção. O efeito seria proteger itens demais, nunca de menos. Não foi testado em macOS 14.
- **Itens do iCloud** — a verificação usa a informação do sistema. Falta conferir em uma conta com iCloud Drive ativo.

## Riscos que permanecem por natureza

- Entre a última verificação e o envio existe um intervalo mínimo em que outro programa pode trocar o arquivo.
- O tamanho enviado não é o espaço recuperado. Clones, snapshots e a própria Lixeira retêm blocos.
- Um app pode precisar do cache removido. Ele o recria, às vezes com novo download.
