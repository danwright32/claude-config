import { expect } from 'claude-code/testing'
import { test } from './mod-kit/tests/hang-ceiling.ts'
import '../hooks/register.ts'
import { kindsWithNoReader } from '../hooks/settled.ts'

test('once the entry file has loaded, every kind of record the clearing out judges has a reader, so none is held in the store for want of one', () => {
  expect(kindsWithNoReader()).toEqual([])
})
