# Photo Editor (iOS / iPadOS)

SwiftUI, iOS 17+, без сторонних библиотек. Универсальное приложение: iPhone (портрет) и iPad (все ориентации, Split View).

## Запуск
Откройте `PhotoEditor.xcodeproj`, выберите симулятор или устройство и нажмите Run.
Для запуска на своём iPhone укажите команду разработчика: PhotoEditor → Signing & Capabilities → Team.

## Что заменить перед публикацией
Всё в `PhotoEditor/App/AppConfig.swift`:
- `appStoreID`, `supportEmail`, `privacyURL` (сейчас заглушки), `termsURL` (стандартное соглашение Apple). Пока заглушки не заменены, сборка Release останавливается с ошибкой (фаза «Check release settings»);
- `weeklyProductID`, `monthlyProductID`, `yearlyProductID` — создайте такие же три подписки в одной группе в App Store Connect; `fallbackPrices` видны только до ответа магазина;
- пробный период: добавьте к недельной подписке Introductory Offer → Free (3 дня). Пейвол берёт длину триала из App Store Connect; `fallbackTrialDays` виден только до ответа магазина;
- платные инструменты перечислены в `EditorTool.isPro` (`Models/EditState.swift`): Retouch, Remove, Background, Light, VHS. Бесплатны без ограничений: Adjust, Filters, Crop, Frame.

Bundle ID `com.appfactory.photoeditor` меняется в настройках таргета. `PhotoEditor.storekit` — тестовые подписки для симулятора.

## Структура
- `App` — точка входа, настройки, аргументы запуска для отладки
- `DesignSystem` — цвета, шрифты, кнопки, диалоги; `UIMetrics` масштабирует макет 390 pt под любой экран
- `Screens` — онбординг, пейвол, главная, проекты, настройки, камера, импорт
- `Editor` — экран редактора, холст, панели, история правок
- `Engine` — рендер (Core Image), лица и люди (Vision), удаление объектов (`inpaint.c`)
- `Services`, `Models` — подписка, медиатека, камера, хранение проектов

Все правки обратимы: проект хранит исходник, версии фото после каждого Remove и рецепт; Remove можно отменить и после повторного открытия. Обработка идёт на устройстве, фото никуда не отправляются.

## Отладка
Аргументы запуска (Debug): `-start home -samples`, `-start editor -tool retouch` и другие, список в `App/DebugLaunch.swift`.
`ScreenTourTests` открывает каждый экран и делает скриншоты.
Сегментация людей и фона в симуляторе не работает (нет Neural Engine): проверяйте Remove → People / Background на устройстве.

Лицензии шрифтов (SIL OFL) — в папке `Licenses`.
