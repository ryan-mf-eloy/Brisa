# Revisão visual do Brisa

**Resultado: aprovada nas telas capturadas, com pendências abaixo**

As capturas vêm do próprio app em execução no macOS 15.8, feitas pelos testes de interface. O artefato de capturas de cada execução do fluxo [Validação](.github/workflows/validacao.yml) guarda todas elas. As métricas são da máquina de teste. Os arquivos são temporários e criados pelos testes.

## Condições

- Tema escuro, escala 1×.
- Janela padrão de 1200 × 800 pt no Mac Intel. No Apple Silicon, a tela da máquina a limita a 1024 × 681 pt.
- A janela mínima foi capturada em 960 × 668 pt, com a barra de título.

## Medidas conferidas nas capturas

| Elemento | Esperado | Medido |
|---|---|---|
| Barra lateral | 92 pt | 92 pt |
| Busca | 324 × 32 pt | 324 × 32 pt |
| Margem do conteúdo | 24 pt | 24 pt |
| Cartões de métricas | 3 na mesma linha | 3, também na janela mínima |

## Telas e estados vistos

| Tela | Estados |
|---|---|
| Visão geral | Sem análise, com análise, rolagem até o disco e janela mínima |
| Processos | Lista com dados reais e janela mínima |
| Armazenamento | Início, em andamento, cancelada, sem leitura e explorador |
| Limpeza | Antes da análise, todas as categorias, filtros, cache por app, arquivos de um app, instaladores, janela mínima, análise cancelada e erro |
| Confirmação e resultado | Item desmarcado na confirmação, itens na Lixeira e itens devolvidos |
| Rede | Rota disponível |

## Problemas encontrados e corrigidos

- O cartão de cache e o estado vazio da Limpeza estavam sem ícone, porque o símbolo usado não existe no macOS. A validação agora confere os nomes.
- O rótulo Ordenar, em Processos, quebrava em duas linhas.
- O ícone de risco mudava de posição conforme a largura da data.
- A mensagem de análise sem leitura dizia “abaixo” em uma tela em que nada aparecia abaixo.
- O horário mostrava a hora com um dígito.
- Os filtros de risco, local e limites ficavam abaixo das categorias, fora da vista em janelas menores. Agora abrem no botão Filtros.
- O resultado da limpeza ainda tinha o título Revisar arquivos.
- O rodapé dizia que a seleção incluía itens fora do filtro mesmo quando não incluía.
- Uma pasta sem tamanho deixava o gráfico em branco. Agora mostra o anel vazio.
- Na janela mínima, o cartão do próximo passo cortava o texto quando o nome do processador era longo.
- Na janela mínima, o texto do uso de RAM encostava nas marcas do medidor.

## Contraste

Calculado a partir das cores da paleta, sem medir a tela. O mínimo recomendado para texto comum é 4,5.

| Par | Contraste |
|---|---|
| Texto principal sobre fundo | 16,7 |
| Texto secundário sobre fundo, cartão e elevado | 8,8 · 7,9 · 5,3 |
| Texto do botão rosa | 6,1 |
| Rosa, violeta e coral sobre cartão | 5,5 · 6,4 · 7,1 |
| Menta, dourado e azul sobre cartão | 8,2 · 9,1 · 7,6 |

## Pendente

- Comparar lado a lado com a imagem de referência `faxina_app.webp`, que não está no repositório.
- Tela Retina.
- Envio à Lixeira em andamento: rápido demais nos testes para ser capturado.
- VoiceOver, textos ampliados e redução de movimento.

A janela, os comandos locais, o logotipo de vento e os termos de sistema são adaptações deliberadas da referência.
