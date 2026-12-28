# Tests with real books

Books belong to the owner and stay outside the repository. This file names a book only by a number and its technical kind: no title, author, quoted text or page picture.

Setup: branch `myca/folio-book-test-856598` from `9cf3b6a`, Release build, iPad Pro 11-inch (M5) simulator with iPadOS 26.5, page sound and background sound off. A simulator does not show the feel of Apple Pencil, real speed, heat or sound.

## Books

Text layers were judged from about 12 pages per book. On import the copy in the library had the same SHA-256 as the original for all 26. To be compared again after reading and writing.

| Book | Kind | Pages | Size | Language |
|---|---|---|---|---|
| 01 | EPUB | | 0.2 MB | English |
| 02 | EPUB | | 1.1 MB | English |
| 03 | PDF, scan without text | 478 | 28.3 MB | English |
| 04 | PDF with text | 392 | 4.3 MB | English |
| 05 | PDF, scan without text | 1016 | 125.4 MB | Persian |
| 06 | EPUB | | 1.3 MB | English |
| 07 | EPUB | | 0.8 MB | English |
| 08 | PDF with text | 200 | 1.3 MB | English |
| 09 | PDF, scan without text | 256 | 22.8 MB | English |
| 10 | PDF, scan without text | 634 | 14.9 MB | Persian |
| 11 | PDF, scan without text | 46 | 3.2 MB | Persian |
| 12 | PDF with text | 1178 | 5.6 MB | English |
| 13 | PDF with text | 726 | 9.1 MB | Persian |
| 14 | PDF, scan without text | 24 | 1.6 MB | English |
| 15 | PDF, text layer has no Persian letters | 160 | 8.9 MB | Persian |
| 16 | PDF with text | 288 | 15.9 MB | English |
| 17 | PDF, scan without text | 77 | 1.1 MB | Persian |
| 18 | PDF, scan without text | 945 | 119.5 MB | Persian |
| 19 | PDF with text | 132 | 4.0 MB | English |
| 20 | PDF with text | 39 | 0.2 MB | English |
| 21 | PDF with text | 136 | 12.0 MB | English |
| 22 | PDF with text | 161 | 2.0 MB | English |
| 23 | PDF with text | 754 | 3.8 MB | English |
| 24 | PDF with text | 120 | 3.4 MB | English |
| 25 | PDF with text | 312 | 26.5 MB | English |
| 26 | PDF, scan without text | 84 | 19.4 MB | Persian |

## Findings

Severity: **blocks build 3** (data loss, crash, unreadable book) or **can wait**. "Seen" was observed; "guess" was not checked.

| No. | Book | Seen | Repeat | Severity | Guess | Reported |
|---|---|---|---|---|---|---|
| 1 | 05, 10, 11, 15, 17, 18, 26 | 7 of 8 Persian PDFs are saved as left to right, also 05 and 11, whose shown titles are in Persian letters. In 18 "next" is on the right | Add a scanned Persian PDF and open it | Can wait, but it meets almost every scanned Persian book. "Pages turn" in the book's details is there to correct it (not tried yet) | `readPdf` guesses from the first 5 pages and falls back to the title only when they give no character at all; 05 gives 7 characters without a letter. The file name is never used | folio-integration, 2026-12-28 |
| 2 | 03, 09, 10, 14, 15, 17, 22, 25, 26 | The title is the file name with underscores, or a scanner's default name (26). The author can be the scanner app or a website (05, 13, 26) | Add the book | Can wait | The PDF's own data is empty or wrong | no |

## Worked

- 26 books added with the system picker in two groups (17 and 9), no refusal. Busy for about 3 seconds each on this Mac.
- 18 (945 pages, scan) opened in about one second and jumped to page 435 with the slider. Resident memory of the simulator process: about 350 MB in the library, 440 to 560 MB in this book.

## Not tested yet

Everything else: opening the other 25 books, turning, contents, selection, search, notes, handwriting, margins, EPUB settings, reopening, statistics, backup and restore.
