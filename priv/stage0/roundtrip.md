# 中文 Markdown 往返

连续中文检索样本，含 **粗体**、*斜体* 和行内代码 `sample_id`。

> 引用：保留全角标点。

| 名称 | 数量 |
| :--- | ---: |
| 苹果 | 2 |

1. 第一项
2. 第二项
   - 嵌套项目
     - [x] 已完成
     - [ ] 未完成

[外部文档](https://example.org/markdown?q=mdnote#links)

![本地示例图](../../attachments/stage0/sample.png)

[纯文本附件](../../attachments/stage0/sample.txt)

~~~javascript
const literal = "../../attachments/stage0/sample.png";
const indented = "  内容  ";
console.log(literal, indented);
~~~

行内公式 $a^2+b^2=c^2$。

$$
\sum_{i=1}^{n} i = \frac{n(n+1)}{2}
$$

~~~mermaid
graph TD
    A[读取] --> B[保存]
~~~
