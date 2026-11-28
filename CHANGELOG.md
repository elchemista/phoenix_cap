# Changelog

## 0.1.0

- Serve Cap challenges, redemption and browser assets under an endpoint plug with `plug PhoenixCap`.
- Protect selected controller actions with `use PhoenixCap, only: [:create]`, or consume tokens explicitly with `PhoenixCap.verify/2` in controllers and LiveViews.
- Render a page-adaptive HEEx widget inside a form, associate it with a form by ID, or use its JavaScript events on their own.
- Bundle Cap widget 0.1.65 and WebAssembly solver 0.0.8. Maintainers can refresh both with `mix phoenix_cap.update`.
