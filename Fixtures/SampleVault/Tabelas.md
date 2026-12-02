# Tabelas

O editor mostra cada tabela como uma grade. Um clique numa célula edita o texto dela.

| Exercício | Séries | Carga (kg) |
| :-------- | :----: | ---------: |
| Agachamento | 4 | 60 |
| Supino | 3 | 40 |
| Remada | 3 | 35 |

Compacta, sem espaços, com apelidos nos links:

|Nota|Para quê|
|---|---|
|[[Imagens e anexos\|Anexos]]|Embeds|
|[[PDF e mídia#Vídeo]]|Vídeos|

Sem as barras das pontas:

Fruta | Preço
--- | ---
Maçã | 3,50
Banana | 2,00

Barras escapadas, código e um ícone:

| Comando | O que faz |
| --- | --- |
| `a \| b` | Passa a saída de `a` para `b` |
| `ls` | Lista os arquivos ![[icone.png\|16]] |

Linhas com células faltando ou sobrando:

| A | B | C |
| - | - | - |
| 1 |
| 1 | 2 | 3 | 4 |

A semana inteira:

| Seg | Ter | Qua | Qui | Sex | Sáb | Dom |
| --- | --- | --- | --- | --- | --- | --- |
| Musculação | Descanso | Musculação | Descanso | Musculação | Corrida longa no parque | Descanso |

| Nota | Comentário |
| --- | --- |
| Uma nota longa | Um texto comprido que não cabe na largura da coluna e precisa quebrar em várias linhas, como os comentários das leituras. |
^tabela-longa

Numa lista e numa citação, a tabela fica em Markdown, como no Obsidian:

- Item com uma tabela embaixo

  | Lista | Valor |
  | --- | --- |
  | a | 1 |

> | Citação | Valor |
> | --- | --- |
> | b | 2 |

Num callout, ela aparece como grade:

> [!note] Callout com tabela
> | Callout | Valor |
> | :-- | --: |
> | Café | 3 |
> | Chá | 4 |
>
> Texto depois da tabela.

> [!tip]+ Num item de lista do callout
> - A grade fica no texto do item e rola para o lado:
>
>   | Livro | Autor | Editora | Ano | Páginas | Gênero | Situação | Começou | Nota | Onde comprei |
>   | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
>   | Grande Sertão: Veredas | João Guimarães Rosa | Companhia das Letras | 1956 | 560 | Romance | Relendo | 2026-11-01 | 5 | https://livraria.exemplo.com.br/grande-sertao |

Mais larga que a página, rola para o lado:

| Livro | Autor | Editora | Ano | Páginas | Gênero | Situação | Começou | Nota | Onde comprei |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Grande Sertão: Veredas | João Guimarães Rosa | Companhia das Letras | 1956 | 560 | Romance | Relendo | 2026-11-01 | 5 | https://livraria.exemplo.com.br/grande-sertao |
| Memórias Póstumas de Brás Cubas | Machado de Assis | Penguin-Companhia | 1881 | 368 | Romance | Lido | 2026-09-15 | 5 | Sebo do Centro |

Links nas células:

| Célula | O que tem |
| --- | --- |
| Leia [[Sintaxe]] antes | Texto em volta do link |
| [Plano de estudos](Plano%20de%20estudos.md) | Link Markdown |
| https://obsidian.md | Endereço solto |
| ![[icone.png\|16]] [[Navegação]] | Ícone e link |

| Fim |
| --- |
| A última tabela da nota |
