/* The whole builder of a Slack round: the channel the code posts to, and the payload it sends.
   How Slack looks is the shared drawing's, so nothing here says it. */
function buildScreen(variant) {
  return SlackMock.channel({ channel: "ops-alerts", messages: [variant.message] });
}
