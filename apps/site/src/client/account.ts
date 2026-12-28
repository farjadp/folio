import type { Lang } from "../lang";
import { openAccountService } from "../account/service";
import type { Screen } from "../account/words";

const place = document.querySelector<HTMLElement>("[data-account]");
const service = await openAccountService();
if (place && service) {
  const { mount } = await import("../account/App");
  mount(place, service, document.documentElement.lang as Lang, place.dataset.account as Screen);
}
