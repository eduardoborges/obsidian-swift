# Sintaxe

Um ==destaque== no meio da frase, e as cores do Obsidian: ==🔴vermelho==, ==🟠laranja==, ==🟡amarelo==, ==🟢verde==, ==🔵azul== e ==🟣roxo==.

Uma nota de rodapé[^1], outra com nome[^ideia] e uma no meio da frase.^[Esta só aparece no modo de leitura.]

Título com sublinhado
---------------------

Tags com emoji: #café ☕ e #🚀lançamento. Com barra antes, \#naoetag e \[[Não é link]] ficam texto.

<!-- Este comentário some no modo de leitura. -->

```swift
struct Nota: Identifiable {
    let id = UUID()
    var título: String // um comentário
}
```

```js
const total = [1, 2, 3].reduce((a, b) => a + b, 0)
```

HTML simples: <u>sublinhado</u>, <s>riscado</s>, <mark>marcado</mark>, H<sub>2</sub>O, x<sup>2</sup>, <kbd>⌘</kbd><kbd>E</kbd> e <span style="color: crimson">uma cor</span>.

<details>
<summary>Clique para abrir</summary>
O texto escondido. **Markdown aqui fica literal.**
</details>

<script>alert("isto nunca roda")</script>

[^1]: https://help.obsidian.md/syntax
[^ideia]: Uma definição
  que continua na linha de baixo.
