---
autor: Frank Herbert
---
# Painel de leituras

A fila, direto da base:

![[Leituras.base#Na fila]]

Os livros do autor desta nota, num bloco que lê `autor` com `this`:

```base
filters:
  and:
    - file.inFolder("Leituras")
    - autor == this.autor
formulas:
  painel: this.file.name
views:
  - type: table
    name: Do autor
    order:
      - file.name
      - paginas
      - nota
      - formula.painel
```
