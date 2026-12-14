// Offline contract check. Use a local descriptor and a simulated site only.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { runInNewContext } from 'node:vm'

const source = readFileSync(new URL('../lib/source_web_account.dart', import.meta.url), 'utf8')
const script = source.split("_reviewDom = r'''")[1].split("'''")[0]
const descriptor = JSON.parse(readFileSync(process.argv[2], 'utf8'))
const url = 'https://example.org/book'
const scope = fields => ({
  querySelectorAll: key => fields[key] || [],
  querySelector: key => fields[key]?.[0]
})
const text = textContent => [{ textContent }]

for (const [area, rule] of Object.entries(descriptor.htmlReviews)) {
  for (const [action, cfg] of Object.entries(rule.nativeForm)) {
    const reply = action === 'reply' ? 123 : null
    let clicks = 0
    const target = {value: '123-789'}
    const trigger = {
      getAttribute: key => key === cfg.attribute ? target.value : '#',
      click: () => { fields[cfg.form] = [form] }
    }
    const rows = [{id: rule.replyPrefix + 123, ...scope({[cfg.trigger]: [trigger]})}]
    const fields = {[rule.items]: rows, [descriptor.webAccount.account]: text('reader')}
    const editor = {
      isContentEditable: true,
      replaceChildren() { this.innerHTML = '' },
      append(node) { this.innerHTML += node },
      dispatchEvent() {}
    }
    const mirror = {}
    const button = {getAttribute: () => null, hasAttribute: () => false, click: () => clicks++}
    const form = {
      method: 'post', tagName: 'FORM', action: url,
      ...scope({[cfg.editor]: [editor], [cfg.submit]: [button],
        [cfg.mirror]: [mirror], [cfg.target]: [target]})
    }
    if (!reply) fields[cfg.form] = [form]
    const document = {
      ...scope(fields), readyState: 'complete',
      createElement: tag => '<' + tag + '>',
      createTextNode: value => value.replaceAll('<','&lt;')
    }
    const run = runInNewContext('(' + script + ')', { URL, location: new URL(url), document, Event })
    const content = 'line\n<img>'
    const args = {url, rule, reply, name:'reader', account:descriptor.webAccount.account, content}
    assert.equal(run({...args, op:'ready'}), 'ready')
    assert.equal(run({...args, op:'prepare',name:'other'}), false)
    if (reply) assert.equal(run({...args,op:'prepare',reply:124}),false)
    Object.assign(args, JSON.parse(run({...args,op:'prepare'})))
    assert.equal(run({...args,op:'editor'}),'ready')
    if (reply) assert.equal(run({...args,op:'send',target:'wrong'}),false)
    assert.equal(run({...args,op:'send',url:url+'2'}),false)
    form.action = 'https://other.example/'
    assert.equal(run({...args,op:'send'}),false)
    form.action = url
    assert.equal(run({...args,op:'send'}),'submitted')
    if (cfg.mirror) assert.equal(mirror.value,'line<br>&lt;img>')
    assert.equal(run({...args,op:'confirm'}),false)
    const posted = {id:rule.replyPrefix+124,...scope({[rule.user]:text('reader'),[rule.content]:text(content)})}
    rows.push(posted)
    assert.equal(run({...args,op:'confirm'}),'confirmed')
    assert.equal(clicks,1)
    console.log(area,action,'OK')
  }
}
