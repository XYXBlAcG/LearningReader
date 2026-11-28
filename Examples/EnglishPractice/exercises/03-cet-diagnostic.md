# 四六级摸底卷

```paper
{
  "schemaVersion": 1,
  "id": "cet-diagnostic",
  "revision": 1,
  "title": "四六级摸底卷",
  "source": "English/docs 原创练习",
  "instructions": "第 1–10 题建议用时 20 分钟，作文另计 25 分钟。请标记猜测作答。听力另测。",
  "materials": [
    {
      "id": "cloze-text",
      "markdown": "When a student council asked the university to extend library hours, it first relied on an online poll. Most respondents supported keeping the building open until midnight. But the poll offered no {{q01}} to a campus-wide extension. To get a clearer picture, the council gathered {{q02}} of how many people would actually use each floor after ten. The gap between general support and likely use became {{q03}} once the figures were broken down by hour. The council argued that the figures could {{q04}} opening one floor, while staffing the whole library would cost more than the expected demand warranted."
    },
    {
      "id": "reading",
      "markdown": "### When Fast Feedback Falls Short\n\nIn a writing course at Westfield College, tutors used to return comments two weeks after each assignment. Students often said they wanted faster feedback. The college tried a new system in which software highlighted possible problems as soon as a draft was uploaded. The software was able to flag missing articles, repeated words and a number of punctuation errors. Students could make changes and resubmit before the deadline, so the number of errors of that kind in final submissions fell.\n\nThe initial results seemed straightforward. Then tutors noticed a difference between students' final submissions and a later task completed without the software. Some students who had submitted accurate essays still made the same mistakes on the later task. Looking more closely, tutors found that many students had accepted suggested changes in batches. They could tell which sentences the software disliked, but they often could not explain what made the revised sentence better.\n\nThe tutors kept the software and redesigned the revision task. Before accepting selected suggestions, students now had to explain the issue in their own words and make a similar correction in a new sentence. If they disagreed with a suggestion, they could give a reason for leaving the sentence alone. The tutors also continued to comment on how an argument was organised and whether the evidence actually supported its conclusion. Those judgements depend on the relationships among ideas spread across a text.\n\nThis approach slowed down revision and covered fewer problems in a single session. The tutors accepted that compromise because they wanted to see whether a correction could carry over to later work. They began using short unaided writing tasks at intervals to check for that effect. Differences between a polished draft and a later unaided draft remained, but comparing the two helped tutors see what students could do for themselves and what still depended on a prompt."
    }
  ],
  "sections": [
    {
      "id": "cloze",
      "title": "Banked Cloze",
      "instructions": "Choose four of the seven words. Use each word at most once and keep its form unchanged.",
      "materialID": "cloze-text",
      "reuseChoices": false,
      "choices": [
        {
          "id": "a",
          "label": "A",
          "text": "precise"
        },
        {
          "id": "b",
          "label": "B",
          "text": "prevent"
        },
        {
          "id": "c",
          "label": "C",
          "text": "alternatives"
        },
        {
          "id": "d",
          "label": "D",
          "text": "apparent"
        },
        {
          "id": "e",
          "label": "E",
          "text": "justify"
        },
        {
          "id": "f",
          "label": "F",
          "text": "gradually"
        },
        {
          "id": "g",
          "label": "G",
          "text": "estimates"
        }
      ],
      "items": [
        {
          "id": "q01",
          "kind": "bankChoice",
          "prompt": "Choose the word for blank (1).",
          "points": 1,
          "skills": [
            "reading.context"
          ],
          "correctChoiceID": "c",
          "explanation": "alternatives to 指替代全面延时的方案。"
        },
        {
          "id": "q02",
          "kind": "bankChoice",
          "prompt": "Choose the word for blank (2).",
          "points": 1,
          "skills": [
            "reading.context"
          ],
          "correctChoiceID": "g",
          "explanation": "estimates of 指对每层使用人数的估计。"
        },
        {
          "id": "q03",
          "kind": "bankChoice",
          "prompt": "Choose the word for blank (3).",
          "points": 1,
          "skills": [
            "reading.context"
          ],
          "correctChoiceID": "d",
          "explanation": "became apparent 表示差距变得明显。"
        },
        {
          "id": "q04",
          "kind": "bankChoice",
          "prompt": "Choose the word for blank (4).",
          "points": 1,
          "skills": [
            "reading.context"
          ],
          "correctChoiceID": "e",
          "explanation": "justify 表示证明开放一层有充分理由。"
        }
      ]
    },
    {
      "id": "reading",
      "title": "Careful Reading",
      "materialID": "reading",
      "items": [
        {
          "id": "q05",
          "kind": "singleChoice",
          "prompt": "What was the immediate effect of introducing the software?",
          "points": 1,
          "skills": [
            "reading.detail"
          ],
          "choices": [
            {
              "id": "a",
              "label": "A",
              "text": "Students submitted their work earlier than before."
            },
            {
              "id": "b",
              "label": "B",
              "text": "Final submissions contained fewer of the errors the software flagged."
            },
            {
              "id": "c",
              "label": "C",
              "text": "Students became better at supporting their arguments."
            },
            {
              "id": "d",
              "label": "D",
              "text": "Tutors took less time to write comments on completed essays."
            }
          ],
          "correctChoiceID": "b",
          "explanation": "第一段说明首次提交中的机器标记类错误减少。"
        },
        {
          "id": "q06",
          "kind": "singleChoice",
          "prompt": "What prompted the tutors to redesign the revision task?",
          "points": 1,
          "skills": [
            "reading.inference"
          ],
          "choices": [
            {
              "id": "a",
              "label": "A",
              "text": "Several students refused to resubmit their work."
            },
            {
              "id": "b",
              "label": "B",
              "text": "The software could only identify repeated words."
            },
            {
              "id": "c",
              "label": "C",
              "text": "Students were paying more attention to organisation than grammar."
            },
            {
              "id": "d",
              "label": "D",
              "text": "Accurate revised essays did not always predict accurate unaided writing."
            }
          ],
          "correctChoiceID": "d",
          "explanation": "第二段指出修订后作文的准确性未必能迁移到无辅助作答。"
        },
        {
          "id": "q07",
          "kind": "singleChoice",
          "prompt": "What does the third paragraph suggest about the purpose of the tutors' own comments?",
          "points": 1,
          "skills": [
            "reading.inference"
          ],
          "choices": [
            {
              "id": "a",
              "label": "A",
              "text": "They addressed issues that required reading across several parts of a draft."
            },
            {
              "id": "b",
              "label": "B",
              "text": "They explained why students should accept most suggested corrections."
            },
            {
              "id": "c",
              "label": "C",
              "text": "They identified difficult grammar mistakes missed by the software."
            },
            {
              "id": "d",
              "label": "D",
              "text": "They showed students how to complete revisions in less time."
            }
          ],
          "correctChoiceID": "a",
          "explanation": "第三段说明论证和证据需要理解篇章关系。"
        },
        {
          "id": "q08",
          "kind": "singleChoice",
          "prompt": "Which outcome would best support the tutors' aim after the redesign?",
          "points": 1,
          "skills": [
            "reading.inference"
          ],
          "choices": [
            {
              "id": "a",
              "label": "A",
              "text": "Students make fewer errors when revising an essay with suggestions available."
            },
            {
              "id": "b",
              "label": "B",
              "text": "Students remember which parts of their earlier essays received the most comments."
            },
            {
              "id": "c",
              "label": "C",
              "text": "Students avoid the same type of error in a new task without prompts."
            },
            {
              "id": "d",
              "label": "D",
              "text": "Students correctly explain more suggestions while reviewing their original drafts."
            }
          ],
          "correctChoiceID": "c",
          "explanation": "第四段强调在新任务中独立避免同类问题。"
        },
        {
          "id": "q09",
          "kind": "singleChoice",
          "prompt": "Which statement best expresses the writer's main point?",
          "points": 1,
          "skills": [
            "reading.main-idea"
          ],
          "choices": [
            {
              "id": "a",
              "label": "A",
              "text": "Fast software feedback is mainly useful when students are under a deadline."
            },
            {
              "id": "b",
              "label": "B",
              "text": "Immediate corrections can improve a draft, while transferring that improvement requires further work."
            },
            {
              "id": "c",
              "label": "C",
              "text": "Tutors should focus on grammar because it can be measured more objectively."
            },
            {
              "id": "d",
              "label": "D",
              "text": "A writing course can assess progress by counting errors in final submissions."
            }
          ],
          "correctChoiceID": "b",
          "explanation": "文章主线是从即时纠错进入能力迁移。"
        }
      ]
    },
    {
      "id": "translation",
      "title": "Paragraph Translation",
      "items": [
        {
          "id": "q10",
          "kind": "translation",
          "prompt": "Translate the paragraph into English.\n\n> 近年来，一些城市开始把废弃的工业建筑改造成公共文化空间。过去，居民只能隔着围栏看到这些建筑。如今，他们可以在那里参观展览，也可以了解当地工人的生活。对许多年轻人来说，这些空间提供了一种在日常生活中接触城市历史的方式。",
          "points": 10,
          "skills": [
            "translation.meaning"
          ],
          "sample": "In recent years, some cities have begun turning abandoned industrial buildings into public cultural spaces. In the past, residents could only see these buildings through fences. Today, they can visit exhibitions there and learn about the lives of local workers. For many young people, these places offer a way to connect with the city's history in their everyday lives.",
          "rubric": [
            {
              "id": "meaning",
              "label": "语义与信息",
              "points": 6,
              "criteria": "覆盖空间改造、过去隔栏观看、现在参观和了解工人生活、日常接触城市历史。"
            },
            {
              "id": "language",
              "label": "语法与表达",
              "points": 4,
              "criteria": "句法自然，词义准确；逐项说明可改之处。"
            }
          ],
          "printLines": 7
        }
      ]
    },
    {
      "id": "writing",
      "title": "Writing",
      "items": [
        {
          "id": "q11",
          "kind": "writing",
          "prompt": "Some universities encourage students to take at least one course outside their major. Do you think this is a good policy? State your position, support it with a specific example, and address one practical difficulty the policy might create.",
          "points": 15,
          "skills": [
            "writing.task"
          ],
          "rubric": [
            {
              "id": "task",
              "label": "任务完成",
              "points": 5,
              "criteria": "有明确立场，给出具体例子，并回应至少一项实际困难。"
            },
            {
              "id": "structure",
              "label": "论证与组织",
              "points": 4,
              "criteria": "各段围绕立场推进，有清楚的连接。"
            },
            {
              "id": "language",
              "label": "语言表达",
              "points": 6,
              "criteria": "词汇准确、句法清晰，具体指出会影响理解的错误。"
            }
          ],
          "minWords": 120,
          "maxWords": 180,
          "printLines": 14
        }
      ]
    }
  ],
  "parts": [
    {
      "id": "reading-translation",
      "title": "阅读与翻译",
      "sectionIDs": [
        "cloze",
        "reading",
        "translation"
      ],
      "minutes": 20
    },
    {
      "id": "writing",
      "title": "作文",
      "sectionIDs": [
        "writing"
      ],
      "minutes": 25
    }
  ]
}
```
