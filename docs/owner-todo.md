# Chubi: що має зробити Володимир

Оновлено 2026-11-12. Те, що не можу зробити я: акаунти, оплата, реєстрації, рішення. Усе інше робить агент (див. дошку `feature-notch-stage1`).

## Тиждень 1: щоб працювало "Sign in with"

### Домен і Cloudflare
- [ ] Вибрати й купити домен для Chubi (далі `<домен>`; простіше в Cloudflare Registrar)
- [ ] Додати домен у Cloudflare (якщо купив деінде: змінити nameserver-и у реєстратора)
- [ ] Створити акаунт Cloudflare, якщо його немає (безкоштовного достатньо)
- [ ] `npm i -g wrangler`, потім `wrangler login`
- [ ] Передати агенту: готово, можна деплоїти Worker (`server/README.md`)
- [ ] Підключити Worker до `auth.<домен>` (Workers → chubi-auth → Custom Domains)
- [ ] Перевірити `https://auth.<домен>/health`

### Пошта і сайт nevercodes.com
- [ ] Пошта на `nevercodes.com`: `dev@` (власник усіх OAuth-апок), `support@`
- [ ] Сайт nevercodes.com (проста сторінка компанії)
- [ ] Прийняти сторінки `<домен>`: `/` , `/privacy`, `/terms`, `/support` (тексти готує агент; ти читаєш і підтверджуєш)
- [ ] Логотип Chubi 512×512 PNG (для екранів згоди; джерело: `Assets/ChubiIcon.png`)
- [ ] Коротко описати, що робить застосунок (1-2 речення, для форм)

### Перший сервіс: Todoist
- [ ] developer.todoist.com → App Management → створити апку "Chubi"
- [ ] Redirect URL: `https://auth.<домен>/callback/todoist`
- [ ] `wrangler secret put TODOIST_CLIENT_ID` і `TODOIST_CLIENT_SECRET` (секрет у чат не писати)
- [ ] `wrangler secret put STATE_SECRET` (довгий випадковий рядок)
- [ ] Перевірити в застосунку: Settings → Integrations → Todoist → Sign in

## Тижні 1-2: перевірки, що тривають тижні (подати зразу)

Зайняти пошту `dev@nevercodes.com`, підготувати відео-демо 60-90 с на кожну.

- [ ] Google (Calendar, Tasks): Cloud Console → OAuth consent screen, підтвердити домен, перевірка (sensitive scopes)
- [ ] Microsoft (To Do, Outlook): Entra → App registrations, publisher verification (потрібен Microsoft Partner account)
- [ ] Notion: Public integration, форма з компанією, privacy, terms
- [ ] Atlassian (Jira): Console → OAuth 2.0 (3LO), форма distribution
- [ ] Slack: api.slack.com/apps, активувати distribution

## Тижні 1-4: швидкі сервіси (без перевірки, за хвилини)
- [ ] Linear (Settings → API → OAuth applications)
- [ ] Asana (developer console)
- [ ] ClickUp (Settings → Apps)
- [ ] GitHub (Settings → Developer settings → OAuth Apps, device flow)
- [ ] Harvest, TickTick
- [ ] Для кожного: redirect `https://auth.<домен>/callback/<сервіс>`, секрети через `wrangler secret put`, тест власним акаунтом

## Тижні 7-10: підписання і продаж
- [ ] Apple Developer акаунт від nevercodes ($99/рік; для компанії потрібен D-U-N-S, може тривати 1-2 тижні: **почати в тиждень 1**)
- [ ] Developer ID Application сертифікат (після акаунта)
- [ ] Обрати платіжний сервіс: Paddle чи Lemon Squeezy, зареєструвати компанію
- [ ] Визначити модель цін: разова / підписка / пакети, пробний період
- [ ] Створити репозиторій на GitHub для Chubi (agent додасть `origin`) і окремий для релізів (оновлення Sparkle)

## Рішення, які потрібні від тебе
- [x] Остаточна назва продукту: Chubi (Чубі)
- [ ] Домен для Chubi: у коді поки заглушка `auth.chubi.invalid` (`OAuthSignIn.serverURL`)
- [ ] Перейменувати репозиторій GitHub на `chubi` і оновити `origin`
- [ ] Модель цін
- [ ] Список перших 10 інтеграцій з тижнів 3-6 (за замовчуванням: Things, TickTick, To Do, Notion, Linear, Asana, ClickUp, Jira, Trello, Toggl)
- [ ] Чи брати Spotify через локальний застосунок (рекомендую), бо в API ліміт 25 користувачів

## Ризики
- Перевірки Google і Microsoft можуть змусити переробляти сторінки, тому подавати раніше.
- Apple Developer для компанії може затягнутись через D-U-N-S: без нього не буде підпису, а без підпису Accessibility скидається після кожної збірки.
