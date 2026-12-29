# Brisa · linguagem visual

A referência principal continua sendo **faxina_app.webp**, fornecida na conversa: tema escuro, lateral com ícones lineares, marca de vento, três métricas lado a lado e as cores abaixo. Não copiar o nome do servidor, URLs, números ou marcas de terceiros. Nesta versão, a interface ficou mais limpa e o logo passou a orientar o desenho.

## Princípios

1. **Um foco por tela.** O espaço livre na visão geral, o gráfico radial no armazenamento, a lista na limpeza, o contador durante uma análise.
2. **O logo é o medidor.** As linhas de vento que se curvam em círculo mostram dados reais ou um trabalho em andamento. Sem leitura, aparecem em repouso, sem cor.
3. **Separar com espaço e tom.** Sem contornos, sem linhas entre itens e sem cartão dentro de cartão.
4. **Dizer uma vez só.** O título da tela não se repete em caminho, abas ou cartões.
5. **Explicar quando a pessoa pede.** Limites de uma medida ficam no botão de informação. Avisos que afetam uma decisão, como risco, proteção e Lixeira, ficam sempre visíveis.

## Medidas

| Elemento | Medida |
|---|---|
| Janela inicial e mínima | 1200 × 800 e 960 × 640 pt, sem barra de título aparente |
| Lateral | 92 pt, sem divisória |
| Margem do conteúdo | 32 pt |
| Cabeçalho da tela | 40 pt de altura, título à esquerda e controles à direita |
| Painel | Raio 20, preenchimento sem contorno, respiro 18–20 |
| Botões, busca e menus | Cápsula de 34 pt |
| Linhas de lista | 36–52 pt, raio 10 ao apontar ou selecionar |

A visão geral cabe sem rolagem a partir da janela mínima. O medidor ocupa cerca de 60% da altura e os três painéis ficam com o restante.

## Tipografia

SF Pro do sistema. Títulos, números grandes e resumos usam a forma arredondada, que acompanha as pontas do logo. Textos e listas usam a forma comum. Título de tela 25, título de seção 17, número principal 44–62, números de painel 28, texto 13, apoio 11–12. A unidade do número grande é menor e mais clara que o valor. Algarismos de largura fixa só em colunas e contadores.

## Cores

| Papel | sRGB |
|---|---|
| Fundo · painel · trilho vazio · elevado | #18181C · #212226 · #2A2B31 · #3B3E46 |
| Texto principal · secundário | #F8F8FA · #B4B6C0 |
| Marca, ação principal e seleção | #FA6195 |
| CPU · memória · disco | #FD8E78 · #A596FF · #49CFB2 |
| Atenção · risco alto e erro | #E3BF77 · #FD8E78 |
| Gráficos (GPU) e gráfico radial | #69ABFA |

- A cor acompanha o assunto: CPU é coral, memória é violeta e disco é menta em todas as telas.
- O valor fica na cor do texto. Um ponto colorido ao lado identifica a série.
- No gráfico radial, a ordem das cores é violeta, menta, coral, azul, rosa e dourado. Nessa ordem, vizinhas continuam distintas também para pessoas com daltonismo.

## Componentes compartilhados

| Componente | Uso |
|---|---|
| `WindGauge` | Até três leituras em linhas paralelas. Só a curva representa o valor, de 0 a 270°. O trecho reto liga o rótulo à curva |
| `WindProgress` | O logo em movimento. Corre enquanto o total é desconhecido e se preenche quando há uma porcentagem |
| `WindRest` | O medidor em repouso, com o símbolo da situação no centro. Só em telas vazias, de espera ou de erro |
| `PageHeader` | Título e controles da tela, sempre na mesma posição |
| `SearchField` | Só aparece onde há uma lista para filtrar. ⌘F leva o foco até ela |
| `ActionStyle` | Botões. Um só botão rosa por área. A variante `quiet` serve a ações que não competem |
| `Segmented` e `PillMenu` | Escolha entre visões e menus, no lugar dos controles azuis do sistema |
| `Figure`, `Stat` e `Fact` | Número grande, número com rótulo e leitura em linha |
| `rowSurface` | Fundo de linha ao apontar, selecionada e, quando útil, com a proporção em um traço de 3 pt sob o texto |
| `InfoTip` | Explicação sob demanda, também lida pelo VoiceOver |
| `Mark` e `MarkToggle` | Marcação de item, grupo ou ajuste, com estado parcial |
| `RiskBadge` | Protegido em cinza, Atenção em dourado, Risco alto em coral, sempre com símbolo e texto |
| `EmptyPane` | Vazio, bloqueio e espera em tela cheia: medidor em repouso, título, explicação curta e ação |
| `VolumeStats` | Capacidade do volume. As parcelas sempre somam o total |
| `Fmt` | Números, tamanhos, datas e caminhos em pt-BR, qualquer que seja o idioma do Mac |

## Visualizações

- **CPU.** Linha coral sobre área translúcida, até cinco minutos. O painel mostra a média e o pico do período, porque o valor atual já está no medidor.
- **Memória.** Bytes em uso, pressão informada pelo macOS e 24 marcas.
- **Cache.** Barra com a parte que pode ser revisada em rosa e a protegida em cinza.
- **Armazenamento.** Arcos concêntricos com ângulo proporcional ao peso e, ao lado, a mesma informação em lista. O [DaisyDisk](https://daisydiskapp.com/img/home/intro-ss2.png) orienta só os arcos e a navegação. Apontar um arco destaca a linha, e apontar a linha destaca o arco.
- **Processos.** O traço de cada linha compara o processo com o maior da lista, na medida escolhida para ordenar.
- **Temperatura.** O medidor vai de 0 a 110 °C e mostra até três partes. O histórico usa uma só escala para todas, com os limites escritos ao lado, e recomeça depois de uma pausa. A cor nunca julga um número: dourado e coral só aparecem com a condição térmica do macOS.
- **Limpeza.** A [MacPaw](https://macpaw.com/support/cleanmymac/knowledgebase/large-and-old) orienta categorias, filtros, seleção, detalhes e resumo fixo.

Sem séries de exemplo quando um dado faltar: a linha do medidor perde a cor e o texto diz o motivo. Usar hora e escopo em vez de avaliações sem base.

Todo desenho usa formas do SwiftUI. Canvas e Swift Charts encerram o app em Macs Intel virtuais, porque dependem de Metal.

## Movimento e acesso

A curva cresce ao abrir a tela e acompanha cada leitura. A tela entra em 0,3 s. A cápsula da lateral desliza até a seção escolhida. Com Reduzir Movimento, nada disso se anima. Usar texto e símbolos ao lado das cores, rótulos de acessibilidade, navegação por teclado e foco visível. Calibrar em capturas reais de macOS e anotar diferenças em design-qa.md.
