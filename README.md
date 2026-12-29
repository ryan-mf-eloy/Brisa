# Brisa

Monitor de recursos e revisão de armazenamento para **macOS 14 Sonoma ou posterior**, em português brasileiro. Projeto nativo em Swift 6, SwiftUI, AppKit e SQLite. Sem conta, telemetria, serviços remotos ou dependências de execução de terceiros.

**Estado da entrega** — código-fonte para uso local. O app compila e passa nos testes em macOS 15 com Xcode 16.4, em Apple Silicon e Intel, inclusive envio e devolução reais pela Lixeira com arquivos descartáveis. Permissões de pastas pessoais, iCloud e macOS 14 ainda dependem de um Mac de uso comum. Comece com arquivos descartáveis. Consulte o [diagnóstico](docs/DIAGNOSTICO.md) e o [relatório](docs/RELATORIO.md).

## Abrir no Mac

1. Instale o Xcode 16 ou posterior e conclua a configuração inicial. Use um Mac Intel ou Apple Silicon compatível com o sistema e o Xcode escolhidos.
2. Mantenha a pasta `BrisaCore` ao lado de `Brisa.xcodeproj`. No Terminal, entre na raiz do projeto e execute o comando abaixo.
3. No Xcode, selecione o esquema **Brisa**, destino **My Mac** e pressione **⌘R**. A assinatura local está configurada como ad hoc. Se o Xcode pedir uma identidade, escolha **Sign to Run Locally** para os destinos locais.

```bash
open Brisa.xcodeproj
```

Para compilar pelo Terminal e abrir o produto local, use o Xcode completo como diretório de desenvolvedor ativo.

```bash
xcodebuild -project Brisa.xcodeproj -scheme Brisa -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath ./DerivedData build
open ./DerivedData/Build/Products/Debug/Brisa.app
```

O projeto não inclui um instalador distribuível ou notarizado.

## Primeira utilização

- **Visão geral** indica o próximo passo, do início da análise ao resultado da limpeza, e mostra CPU, memória, pressão informada pelo sistema, cache da análise e capacidade do volume. A CPU precisa de duas leituras para o primeiro valor e de mais uma para traçar a linha. A RAM é estimada e pode divergir do Monitor de Atividade. A cor de pressão não é inferida da porcentagem de RAM.
- **Processos** permite ordenar por CPU ou memória residente e filtrar por nome ou PID. A CPU individual pode passar de 100%. O pedido de encerramento normal está limitado a aplicativos gráficos elegíveis da conta atual. Salve o trabalho antes de confirmar. O Brisa nunca força o encerramento.
- **Temperatura** mostra o ponto mais quente do processador, dos gráficos e do disco, as ventoinhas e a condição térmica informada pelo macOS. Em **Sensores** estão todos os valores reconhecidos, com mínima e máxima da sessão. O Brisa só lê e não controla ventoinhas. Os sensores mudam conforme o modelo e não são documentados pela Apple. Se o seu Mac não informar nenhum, a tela diz isso.
- **Armazenamento** oferece análise rápida e profunda. Para o primeiro teste, desmarque os locais sugeridos e adicione uma pasta descartável dentro de Downloads. Inicie a análise, abra as pastas pelo gráfico ou pela lista e confira os locais ignorados. Cancelar preserva resultados disponíveis só para consulta.
- **Limpeza** mostra quantidade e tamanho por categoria e filtra por risco, localização, idade e tamanho. O cache aparece agrupado por app. Nada começa marcado. Cache, Vazios e Instaladores permitem marcar todos os elegíveis. Arquivos pessoais e aplicativos são marcados um a um ou por página de até 100 itens. A confirmação reúne inclusive as marcações fora do filtro e permite retirar itens. Aplicativos exigem uma confirmação adicional. O envio mostra o progresso e pode ser interrompido.
- **Rede** observa a rota informada pelo sistema e explica restrições. Não mede velocidade ou latência, não transmite testes e não muda ajustes.

Atalhos de navegação em ordem de seção de **⌘1** a **⌘6**, **⌘F** para busca e **⌘R** para atualizar as leituras dentro do app.

## Acessos e segurança

A compilação local usa Hardened Runtime sem App Sandbox. O macOS mantém TCC, SIP e permissões Unix. Não execute como administrador. O painel não exige Acesso Total ao Disco. Uma análise pode provocar solicitações do sistema para pastas específicas. Negar é permitido. Confira os avisos em Armazenamento. Se quiser, revise **Ajustes do Sistema → Privacidade e Segurança → Arquivos e Pastas**. Acesso Total ao Disco é opcional e não desbloqueia a seleção de itens protegidos.

O inventário guarda metadados em SQLite temporário, sem histórico persistente. O mapa profundo cobre o volume de sistema e os dados locais acessíveis do disco de inicialização. Links simbólicos, outros volumes, itens não baixados e raízes conhecidas de nuvem ficam de fora. O tamanho usa blocos alocados. Pastas podem estar incompletas, e clones, compressão, snapshots e espaço purgável afetam o resultado.

O Brisa limita a remoção aos locais pessoais permitidos, arquivos de cache revisáveis e pacotes de terceiros instalados diretamente em `/Applications` ou `~/Applications` que passem pelas verificações. Itens internos de pacotes e arquivos associados não são incluídos ao remover o app. Arquivos ambíguos devem ser conferidos manualmente. Cada seleção é revalidada. Em caso de falha, não há tentativa de exclusão permanente.

**Recuperação** — no resultado da limpeza, **Desfazer envio** devolve os itens ao local original sem substituir nada. O resultado some ao iniciar outra análise ou fechar o Brisa. Depois disso, abra a Lixeira e escolha **Colocar de Volta** quando disponível. O Brisa não esvazia a Lixeira. O espaço livre pode não mudar imediatamente. O tamanho enviado não equivale ao espaço recuperado.

## Validação

```bash
swift test --package-path BrisaCore
swift test --package-path BrisaCore -c release
xcodebuild -project Brisa.xcodeproj -scheme Brisa -destination 'platform=macOS' test
```

Os testes do pacote usam arquivos isolados e uma movimentação simulada. O esquema Xcode acrescenta leituras reais, envio e devolução pela Lixeira de **arquivos temporários criados pelos próprios testes** e o fluxo completo com XCUITest. Os testes de interface apontam o app para uma pasta descartável pela variável `BRISA_TEST_HOME`, aceita somente em Debug. É necessário ter sessão gráfica ativa e autorizar a automação de testes se o macOS solicitar. Para executar somente os testes sem interface, acrescente `-only-testing:BrisaTests` ao comando do Xcode.

No Linux, somente o pacote é portável. Ele requer Swift 6 e os cabeçalhos e a biblioteca de desenvolvimento do SQLite 3. Não há versão do aplicativo para Linux.

## Documentação

- [Diagnóstico e prioridades](docs/DIAGNOSTICO.md)
- [Especificação funcional](docs/ESPECIFICACAO.md)
- [Design system e referências](docs/DESIGN_SYSTEM.md)
- [Arquitetura, permissões e segurança](docs/ARQUITETURA.md)
- [Plano de implementação](docs/PLANO.md)
- [Roteiro de testes no Mac](docs/TESTES.md)
- [Estado da comparação visual](design-qa.md)
- [Resultados e pendências](docs/RELATORIO.md)

Licença [MIT](LICENSE).
