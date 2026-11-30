# Fórmulas e diagramas

Fórmulas em TeX, como no Obsidian: $e^{i\pi} + 1 = 0$ no meio da frase, e $\sqrt{a^2 + b^2}$ também.

Um bloco ocupa as próprias linhas:

$$
\int_0^1 x^2 \, dx = \frac{1}{3}
$$

Quantias com cifrão continuam texto: custa $5 ou $10.

> Numa citação, sozinha na linha:
> $$\sum_{i=1}^{n} i = \frac{n(n+1)}{2}$$

Química com mhchem: $\ce{2H2 + O2 -> 2H2O}$.

## Energia $E = mc^2$

Um fluxograma. Os nós com a classe `internal-link` abrem a nota com o nome deles:

```mermaid
graph TD
    A[Bem-vindo] --> B[Tabelas]
    A --> C[Navegação]
    B --> D{Funciona?}
    D -->|Sim| E[Pronto]
    D -->|Não| A
    class A,B,C internal-link;
```

Um diagrama com erro mostra o código:

```mermaid
graph TD
    A -->
```
