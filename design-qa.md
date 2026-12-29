# Revisão visual do Brisa

**Resultado: aprovada nas telas capturadas, com pendências abaixo**

As capturas vêm do próprio app em execução no macOS 15.8, feitas pelos testes de interface. O artefato de capturas de cada execução do fluxo [Validação](.github/workflows/validacao.yml) guarda todas elas. As métricas são da máquina de teste. Os arquivos são temporários e criados pelos testes. As regras conferidas estão na [linguagem visual](docs/DESIGN_SYSTEM.md).

## Condições

- Tema escuro, escala 1×.
- Janela padrão de 1200 × 800 pt no Mac Intel. No Apple Silicon, a tela da máquina a limita a 1024 × 681 pt.
- A janela mínima foi capturada em 960 × 668 pt, com a barra de título.

## Medidas conferidas nas capturas

| Elemento | Esperado | Medido |
|---|---|---|
| Início do conteúdo, depois da lateral e da margem | 92 + 32 pt | 124 pt |
| Botões, busca e menus | 34 pt de altura | 34 pt |
| Medidor da visão geral | Encosta na margem direita, sem tocar os painéis | Sim, nos três tamanhos de janela |
| Visão geral | Sem rolagem a partir da janela mínima | Sim |

## Telas e estados vistos

| Tela | Estados |
|---|---|
| Visão geral | Sem análise, com análise e janela mínima |
| Processos | Lista com dados reais, detalhes de um processo e janela mínima |
| Temperatura | Com dados reais: resumo e sensores no Intel, e máquina sem sensores no Apple Silicon. Com dados de teste, identificados na tela: busca, janela mínima em °F e aquecimento |
| Armazenamento | Análise rápida, análise profunda antes de iniciar, em andamento, cancelada, sem leitura e explorador |
| Limpeza | Antes da análise, todas as categorias, filtros, cache por app, arquivos de um app, instaladores, janela mínima, análise cancelada e erro |
| Confirmação e resultado | Item desmarcado na confirmação, itens na Lixeira e itens devolvidos |
| Rede | Rota disponível |

## Corrigido durante o redesenho

- Instaladores aparecia cortado na lista de categorias.
- A barra de proporção atrás de cada linha cortava os nomes no meio. Agora é um traço sob o texto.
- O texto ao lado dos ícones começava em posições diferentes, porque cada símbolo tem uma largura.
- Os filtros de risco e local usavam menus do sistema, com fundo branco e destaque próprio.
- O botão Ajustes de Rede quase encostava no desenho.
- O andamento da análise aparecia duas vezes na tela de Armazenamento.
- Depois de desfazer, o resultado destacava “0 byte na Lixeira”. Agora diz quantos itens voltaram.
- Uma falha de devolução mostrava também “Na Lixeira”, mesmo quando o item já não estava lá.
- O texto de orientação da busca, desenhado pelo sistema, ficava escuro demais.
- A data quebrava em duas linhas nos detalhes da Limpeza.
- Uma análise cancelada mostrava o horário sem dizer que era o do cancelamento.

## Corrigido antes do redesenho

- O cartão de cache e o estado vazio da Limpeza estavam sem ícone, porque o símbolo usado não existe no macOS. A validação agora confere os nomes.
- O ícone de risco mudava de posição conforme a largura da data.
- O horário mostrava a hora com um dígito.
- Os filtros de risco, local e limites ficavam abaixo das categorias, fora da vista em janelas menores. Agora abrem no botão Filtros.
- O resultado da limpeza ainda tinha o título Revisar arquivos.
- Uma pasta sem tamanho deixava o gráfico em branco. Agora mostra o anel vazio.

## Contraste

Calculado a partir das cores da paleta, sem medir a tela. O mínimo recomendado para texto comum é 4,5.

| Par | Contraste |
|---|---|
| Texto principal sobre fundo, painel e elevado | 16,7 · 15,0 · 10,1 |
| Texto secundário sobre fundo, painel e elevado | 8,8 · 7,9 · 5,3 |
| Texto do botão rosa | 6,1 |
| Rosa sobre fundo, em ações de texto | 6,1 |
| Coral e dourado sobre painel, em avisos | 7,1 · 9,1 |

As linhas do medidor têm de 6,1 a 9,1 de contraste com o fundo. O trilho vazio é discreto de propósito, com 1,3, e o valor sempre aparece em texto.

## Pendente

- Comparar lado a lado com a imagem de referência `faxina_app.webp`, que não está no repositório.
- Tela Retina.
- Temperatura com os sensores de um Mac com Apple Silicon.
- Envio à Lixeira em andamento: rápido demais nos testes para ser capturado.
- VoiceOver, textos ampliados e redução de movimento.
- Animações: as capturas são estáticas.

A janela, os comandos locais, o logotipo de vento e os termos de sistema são adaptações deliberadas da referência.
