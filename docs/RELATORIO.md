# Relatório da consolidação

Parte do código em `main` (`3981b11`), preservando arquitetura, identidade visual e comportamento conservador da limpeza. Os problemas encontrados, com evidências e prioridades, estão no [diagnóstico](DIAGNOSTICO.md).

## O que mudou

### Limpeza e proteção

- **Mais protegido** — credenciais (`.ovpn`, `.gpg` e outras), downloads em andamento, arquivos de projetos com Git, Mercurial ou Subversion e itens sincronizados com o iCloud não podem mais ser marcados.
- **Cache por app** — os arquivos aparecem agrupados pelo app de origem, com nome e ícone quando ele está instalado. Dá para marcar um app inteiro ou abrir a lista de arquivos.
- **Seleção previsível** — nada começa marcado. Marcar todos existe só em Cache, Vazios e Instaladores. Limpar filtros não desmarca nada. Se um limite novo retirar itens da seleção, o Brisa avisa quantos.
- **Confirmação que permite retirar** — a última tela mostra caminho, tamanho, risco e motivo, com os itens de risco alto primeiro, e aceita desmarcar. Não aceita acrescentar.
- **Envio acompanhado** — barra de progresso, nome do item e botão Interromper. O que já foi enviado fica na Lixeira, e o resto não é tocado.
- **Desfazer** — o relatório devolve um item ou todos ao local original. A devolução confere se o arquivo na Lixeira é o mesmo e falha se já houver outro no destino.
- **Motivos claros** — item alterado, removido, em uso, sem permissão, volume sem Lixeira ou falta de espaço têm textos próprios, com atalho para o ajuste do macOS quando a causa é permissão.

### Busca e análise

- A busca ignora acentos e maiúsculas. No explorador, compara só os nomes do nível aberto.
- A ordem por nome usa o nome, não o caminho.
- Cada categoria mostra quantidade e tamanho.
- Avisos de leitura em português. Pastas podem ser arrastadas do Finder e retiradas da lista.
- Um link escolhido como pasta gera uma explicação, sem ser seguido.

### Novo visual

A interface foi redesenhada sobre a mesma identidade: tema escuro, paleta e marca de vento. As regras estão na [linguagem visual](DESIGN_SYSTEM.md).

- **O logo virou o medidor.** Na visão geral, três linhas de vento se curvam conforme o uso de CPU, memória e disco. Durante a análise e o envio à Lixeira, o mesmo desenho mostra o trabalho em andamento. Em telas vazias, aparece em repouso.
- **Um foco por tela.** A visão geral destaca o espaço livre e a próxima ação, e cabe sem rolagem também na janela mínima.
- **Menos elementos.** Saíram a barra de título, a barra superior fixa, as abas e o caminho repetidos, os contornos dos cartões e as linhas divisórias. A busca só aparece onde filtra uma lista.
- **Explicações sob demanda.** Os limites de cada medida abrem no botão de informação. Avisos de risco, proteção e Lixeira continuam visíveis.
- **Listas com proporção.** Um traço sob cada linha compara tamanhos de pastas e consumo de processos. No armazenamento, apontar a lista destaca o gráfico, e o contrário também.
- **Cores com papel fixo.** CPU é coral, memória é violeta, disco é menta e rosa indica ação ou seleção. A ordem das cores do gráfico radial foi verificada para daltonismo.
- **Controles próprios.** Botões, busca, menus, seletores e caixas de marcação seguem um só desenho. A confirmação continua com caminhos completos.
- **Movimento curto**, desligado com Reduzir Movimento.

### Temperatura

- **Tela própria** com o ponto mais quente, a média, até três partes no medidor, o histórico de dez minutos, as ventoinhas e a condição térmica do macOS.
- **Todos os sensores reconhecidos**, por parte do Mac, com valor atual, mínima e máxima da sessão, busca, °C ou °F e cópia para planilha.
- **Leitura honesta.** Os sensores não são documentados pela Apple. O código original aparece ao lado do nome, valores impossíveis são descartados e códigos sem descrição pública são apenas contados. Sem sensor, a tela diz isso.
- **Sem julgar pelo número.** O aviso de calor vem só da condição térmica do macOS e leva aos processos que mais usam a CPU.
- **Só leitura.** O Brisa não altera ventoinhas nem ajustes de energia.

### Monitoramento e interface

- **Próximo passo** na visão geral: analisar, acompanhar, revisar, continuar a seleção ou ver o resultado.
- As três leituras ficam lado a lado também na janela mínima. A barra lateral ganhou nomes.
- O volume separa o espaço que o macOS pode liberar sozinho, o que explica a diferença em relação ao Finder.
- Atualizar duas vezes seguidas ou receber contadores repetidos do macOS não apaga mais o gráfico. A CPU dos processos aparece em cerca de 1 segundo.
- Números, tamanhos e datas sempre em pt-BR.
- Vazio, erro, espera e cancelamento seguem um só padrão, com uma ação quando ela existe.
- Setas, espaço e retorno funcionam na lista da Limpeza.
- Risco, local e limites ficam no botão Filtros, sempre à vista.
- O cartão de cache e o estado vazio da Limpeza passaram a ter ícone.
- O app não fecha mais ao desenhar gráficos em um Mac Intel virtual. Histórico, medidor, barras e gráfico radial usam formas do SwiftUI, com o mesmo aspecto.

## Validação

| Verificação | Ambiente | Resultado |
|---|---|---|
| Compilação Debug e Release do app | macOS 15.8, Xcode 16.4 | Aprovada. A versão original não compilava |
| App em Release aberto por 20 segundos | macOS 15.8 | Continua aberto |
| App, Lixeira real, métricas comparadas ao sistema, sensores e geometria do medidor | macOS 15.8 | 42 testes, 0 falhas |
| Interface: telas, temperatura, limpeza, desfazer, teclado, cancelamento e erro | macOS 15.8 | 6 testes, 0 falhas |
| Núcleo em Debug e Release | macOS 15.8 | 35 testes em cada, 0 falhas |
| Núcleo em Debug | Ubuntu 24.04, Swift 6 | 35 testes, 0 falhas |
| Análise de 302 mil itens sintéticos | Ubuntu 24.04 | 13 s de leitura. Cada consulta em até 0,35 s |

As linhas de macOS valem para Apple Silicon e Intel, ambos em máquinas virtuais. Execução completa mais recente, com o novo visual e o monitor de temperatura: [52533386543](https://github.com/ryan-mf-eloy/Brisa/actions/runs/52533386543), no commit `308c3c5`.

As telas estão na [revisão visual](../design-qa.md).

Todos os testes de limpeza usam arquivos criados por eles em pastas temporárias. Os itens enviados à Lixeira voltaram por devolução. Nenhum arquivo pessoal foi analisado ou removido.

## Problemas restantes

- A devolução vale enquanto o resultado estiver aberto. Depois de outra análise ou de fechar o Brisa, use Colocar de Volta na Lixeira.
- A marcação em massa vai até 50 mil itens por vez. O Brisa avisa ao atingir o limite.
- No explorador radial, a navegação por teclado depende do acesso por teclado do macOS.
- O app não tem assinatura de distribuição nem notarização. Compile pelo Xcode.
- Existe um intervalo mínimo entre a última verificação e o envio. Evite reorganizar a mesma pasta durante a limpeza.

## O que não foi possível validar

- Sensores de um Mac com Apple Silicon, inclusive os eventos de temperatura e a bateria. A máquina virtual não informa nenhum. No Intel, a leitura foi conferida com 17 sensores reais do Mac que hospeda a máquina virtual, mas a ventoinha apareceu com 0 rpm e não foi comparada com outro monitor.
- Pedidos de permissão do macOS para pastas pessoais, com aceitar e negar.
- Leitura e devolução pela Lixeira sem Acesso Total ao Disco.
- Itens do iCloud Drive, em especial os disponíveis só na nuvem.
- macOS 14 e Macs físicos. Os testes rodaram em máquinas virtuais.
- Tela Retina.
- Comparação com a imagem de referência, que não está no repositório.
- Remoção de um aplicativo instalado, inclusive o pedido de Gerenciamento de Apps.
- Análise profunda de um disco em uso.
- VoiceOver com uma pessoa usuária, fluidez das animações e consumo de energia no Instruments.

O [roteiro de testes](TESTES.md) traz os passos para conferir cada ponto em um Mac.
